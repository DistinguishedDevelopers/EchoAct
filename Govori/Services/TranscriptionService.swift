import Foundation
import AVFoundation
import NaturalLanguage
import TinyASR

enum TranscriptionEngine: String, Codable, Sendable, CaseIterable {
    case fluidAudio = "FluidAudio"
    case appleSpeech = "Apple Speech"
    case tinyASR = "TinyASR"
    case apiProvider = "API Provider"
}

enum TranscriptionAPIFormat: String, Codable, Sendable, CaseIterable {
    case whisper = "Whisper"
    case chatCompletions = "Chat Completions"
    case assemblyAI = "AssemblyAI"
}

enum TranscriptionError: Error, LocalizedError {
    case modelNotLoaded
    case recordingEmpty
    case apiFailed(String)

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded: "Speech recognition model is not loaded yet."
        case .recordingEmpty: "No audio was recorded."
        case .apiFailed(let msg): "API transcription failed: \(msg)"
        }
    }
}

enum TranscriptionEvent: Sendable {
    case newTranscription(String)
    case processedTextAvailable(String)
    case processedTextCleared
}

@MainActor
@Observable
final class TranscriptionService {
    var state: TranscriptionState = .idle
    var lastTranscription: String? {
        didSet {
            guard lastTranscription != oldValue, let text = lastTranscription, !text.isEmpty else { return }
            eventContinuation?.yield(.newTranscription(text))
        }
    }
    var lastProcessedText: String? {
        didSet {
            guard lastProcessedText != oldValue else { return }
            if let processed = lastProcessedText, !processed.isEmpty {
                eventContinuation?.yield(.processedTextAvailable(processed))
            } else if lastProcessedText == nil {
                eventContinuation?.yield(.processedTextCleared)
            }
        }
    }
    var detectedLanguage: String?
    var activeEngine: TranscriptionEngine?
    /// Text recognized so far while recording with a streaming engine (nil otherwise).
    var livePartialText: String?

    @ObservationIgnored private(set) var events: AsyncStream<TranscriptionEvent>
    @ObservationIgnored private var eventContinuation: AsyncStream<TranscriptionEvent>.Continuation?

    init() {
        var continuation: AsyncStream<TranscriptionEvent>.Continuation!
        events = AsyncStream { continuation = $0 }
        eventContinuation = continuation
    }

    /// Parakeet lives in a downloadable plugin (see `ParakeetPlugin.swift`), so the app binary does not contain it.
    let parakeetPlugin = ParakeetPluginManager()
    private var parakeetBridge: ParakeetPluginBridge?
    private let appleSpeechActor = AppleSpeechActor()
    private let tinyASRActor = TinyASREngine(
        modelsDirectory: Constants.modelsDirectory.appendingPathComponent("tinyasr", isDirectory: true)
    )
    // Streaming (TinyASR): mic buffers -> resampler -> AsyncStream -> feeder task -> actor.push
    private var streamResampler: StreamingResampler?
    private var streamContinuation: AsyncStream<[Float]>.Continuation?
    private var streamFeederTask: Task<Void, Never>?
    // Live preview for engines that only transcribe finished recordings (Apple Speech, Parakeet).
    private var appleLiveSession: AppleLiveSession?
    private var parakeetPreview: ParakeetPreviewState?
    private var parakeetPreviewTask: Task<Void, Never>?
    private var apiProviderConfig: LLMProviderConfig?
    private var apiTranscriptionModel: String = "whisper-1"
    private var apiFormat: TranscriptionAPIFormat = .whisper
    private var apiTranscriptionPrompt: String = "Transcribe this audio accurately. Return only the transcription, nothing else."
    private var assemblyAISpeechModel: String = "universal-3-pro"
    private var assemblyAILanguageDetection: Bool = true

    /// Download/preparation of Parakeet (plugin + models), independent of which engine is currently active, so it can
    /// keep running while the user looks at other engines.
    enum ParakeetPreparation: Equatable {
        case idle
        case preparing
        case ready
        case failed(String)
    }

    private(set) var parakeetPreparation: ParakeetPreparation = .idle
    private var parakeetPrepareTask: Task<Void, Never>?

    /// Starts downloading and loading Parakeet in the background (no-op if already running or done).
    func prepareParakeet() {
        if parakeetBridge != nil { parakeetPreparation = .ready; return }
        guard parakeetPrepareTask == nil else { return }
        parakeetPreparation = .preparing
        parakeetPrepareTask = Task {
            do {
                // Downloads the plugin first if this is the first time Parakeet is used.
                let bridge = try await parakeetPlugin.ensureLoaded()
                try await bridge.loadModels()
                parakeetBridge = bridge
                parakeetPreparation = .ready
                print("Parakeet models loaded successfully")
            } catch {
                if Task.isCancelled || error is CancellationError {
                    print("Parakeet preparation cancelled")
                    parakeetPreparation = .idle
                } else {
                    print("Parakeet failed to prepare: \(error.localizedDescription)")
                    parakeetPreparation = .failed(error.localizedDescription)
                }
            }
            parakeetPrepareTask = nil
        }
    }

    func cancelParakeetPreparation() {
        parakeetPrepareTask?.cancel()
    }

    /// Makes Parakeet the active engine, preparing it first if needed.
    /// - Parameter fallbackToAppleSpeech: when Parakeet cannot be loaded, switch to Apple Speech (app startup). Onboarding
    ///   passes `false` so the user sees the error and can retry. A cancelled load just goes back to idle.
    func loadModels(fallbackToAppleSpeech: Bool = true) async {
        state = .loading
        print("Loading transcription models (Parakeet)...")

        prepareParakeet()
        await parakeetPrepareTask?.value

        switch parakeetPreparation {
        case .ready:
            activeEngine = .fluidAudio
            state = .ready
            print("Transcription system ready (engine: Parakeet)")
        case .failed(let message):
            guard fallbackToAppleSpeech else {
                state = .error(message)
                return
            }
            print("Falling back to Apple Speech...")
            await loadAppleSpeechFallback()
        case .idle, .preparing:
            state = .idle // cancelled
        }
    }

    func loadAppleSpeech() async {
        state = .loading
        await loadAppleSpeechFallback()
    }

    func loadTinyASR() async {
        state = .loading
        let model = TinyASRModel.selected
        print("Loading transcription models (TinyASR \(model.rawValue))...")
        do {
            try await tinyASRActor.load(model, paragraphs: TinyASRModel.paragraphsEnabled)
            activeEngine = .tinyASR
            state = .ready
            print("Transcription system ready (engine: TinyASR, model: \(model.rawValue))")
        } catch {
            print("TinyASR failed to load: \(error.localizedDescription)")
            activeEngine = nil
            state = .error("TinyASR failed to load: \(error.localizedDescription)")
        }
    }

    func loadAPIProvider(config: LLMProviderConfig, model: String, format: TranscriptionAPIFormat, prompt: String, assemblyAISpeechModel: String = "universal-3-pro", assemblyAILanguageDetection: Bool = true) {
        apiProviderConfig = config
        apiTranscriptionModel = model
        apiFormat = format
        apiTranscriptionPrompt = prompt
        self.assemblyAISpeechModel = assemblyAISpeechModel
        self.assemblyAILanguageDetection = assemblyAILanguageDetection
        activeEngine = .apiProvider
        state = .ready
        print("Transcription system ready (engine: API Provider - \(config.name), model: \(model), format: \(format.rawValue))")
    }

    private func loadAppleSpeechFallback() async {
        let available = await appleSpeechActor.initialize()
        if available {
            activeEngine = .appleSpeech
            state = .ready
            print("Transcription system ready (engine: Apple Speech)")
        } else {
            activeEngine = nil
            state = .error("No transcription engine available. Parakeet failed to load and Apple Speech is unavailable.")
        }
    }

    func transcribe(buffers: sending [AVAudioPCMBuffer]) async -> String? {
        guard !buffers.isEmpty else {
            print("transcribe: No buffers provided")
            cancelStreaming()
            return nil
        }
        state = .processing
        // The live preview must be fully stopped (no call in flight) before the final pass starts.
        await endLivePreview()

        do {
            let text: String
            switch activeEngine {
            case .fluidAudio:
                text = try await transcribeWithFluidAudio(buffers: buffers)
            case .appleSpeech:
                text = try await appleSpeechActor.transcribe(buffers: buffers)
            case .tinyASR:
                text = try await transcribeWithTinyASR(buffers: buffers)
            case .apiProvider:
                text = try await transcribeWithAPI(buffers: buffers)
            case nil:
                state = .error("No transcription engine available")
                return nil
            }

            print("Transcription complete (\(activeEngine?.rawValue ?? "unknown")): \"\(text.prefix(100))\"")
            lastTranscription = text
            detectedLanguage = detectLanguage(text)
            state = .ready
            return text
        } catch {
            print("Transcription error: \(error.localizedDescription)")
            state = .error(error.localizedDescription)
            return nil
        }
    }

    func transcribeFile(url: URL) async -> String? {
        state = .processing
        do {
            let text = try await transcribeAudioFile(url: url)
            lastTranscription = text
            detectedLanguage = detectLanguage(text)
            state = .ready
            return text
        } catch {
            state = .error(error.localizedDescription)
            return nil
        }
    }

    enum RemoteTranscriptionError: Error {
        /// Dictation or another job is using the engine right now.
        case busy
    }

    /// Transcribes an uploaded file for the local server. Leaves history, the widget text and the engine state alone
    /// (apart from marking the engine busy while it works), and refuses while the engine is not idle.
    func transcribeForServer(url: URL) async throws -> String {
        guard state == .ready else { throw RemoteTranscriptionError.busy }
        state = .processing
        defer { if state == .processing { state = .ready } }
        return try await transcribeAudioFile(url: url)
    }

    /// Runs the active engine over an audio file of any supported format.
    private func transcribeAudioFile(url: URL) async throws -> String {
        switch activeEngine {
        case .fluidAudio:
            let samples = try AudioResampling.samples(fromFile: url)
            guard let parakeetBridge else { throw TranscriptionError.modelNotLoaded }
            return try await parakeetBridge.transcribe(samples: samples)
        case .appleSpeech:
            return try await appleSpeechActor.transcribeFile(url: url)
        case .tinyASR:
            let samples = try AudioResampling.samples(fromFile: url)
            return try await tinyASRActor.transcribe(samples: samples, languages: TinyASRModel.languages)
        case .apiProvider:
            let audioData = try Data(contentsOf: url)
            switch apiFormat {
            case .whisper:
                return try await sendToWhisperAPI(audioData: audioData, filename: url.lastPathComponent)
            case .chatCompletions:
                return try await sendToChatCompletionsAPI(audioData: audioData)
            case .assemblyAI:
                return try await sendToAssemblyAI(audioData: audioData)
            }
        case nil:
            throw TranscriptionError.apiFailed("No transcription engine available")
        }
    }

    // MARK: - API Provider

    private func transcribeWithAPI(buffers: [AVAudioPCMBuffer]) async throws -> String {
        let wavData = encodeWAV(buffers: buffers)
        guard !wavData.isEmpty else {
            throw TranscriptionError.recordingEmpty
        }
        switch apiFormat {
        case .whisper:
            return try await sendToWhisperAPI(audioData: wavData, filename: "recording.wav")
        case .chatCompletions:
            return try await sendToChatCompletionsAPI(audioData: wavData)
        case .assemblyAI:
            return try await sendToAssemblyAI(audioData: wavData)
        }
    }

    /// Enriches API error messages with hints when the error likely indicates a format/provider mismatch.
    private func enrichedAPIError(statusCode: Int, body: String, context: String = "") -> String {
        let prefix = context.isEmpty ? "HTTP \(statusCode)" : "\(context) HTTP \(statusCode)"
        // Truncate very long error bodies (HTML pages, etc.)
        let trimmedBody = body.count > 300 ? String(body.prefix(300)) + "..." : body

        guard statusCode == 404 || statusCode == 405 || statusCode == 406 else {
            return "\(prefix): \(trimmedBody)"
        }

        // Only add a specific hint for AssemblyAI mismatches — that's the one protocol
        // we know for certain is incompatible with OpenAI-style endpoints and vice versa.
        let hint: String?
        if apiFormat == .assemblyAI {
            hint = "The selected provider may not be an AssemblyAI endpoint. Make sure you're using a provider with base URL api.assemblyai.com."
        } else if apiProviderConfig?.baseURL.lowercased().contains("assemblyai.com") == true
                    && !(apiProviderConfig?.baseURL.lowercased().contains("llm-gateway") ?? false) {
            hint = "The AssemblyAI API uses its own protocol. Select the \"AssemblyAI\" format in Audio settings, or use a different provider."
        } else {
            hint = "This endpoint may not be supported by the selected provider. Check the API format and provider combination in Audio settings."
        }
        return "\(prefix): \(trimmedBody)\n\n\(hint ?? "")"
    }

    /// Send audio via multipart POST to /audio/transcriptions (OpenAI Whisper-compatible)
    private func sendToWhisperAPI(audioData: Data, filename: String) async throws -> String {
        guard let config = apiProviderConfig else {
            throw TranscriptionError.modelNotLoaded
        }

        let url = URL(string: "\(config.baseURL)/audio/transcriptions")!
        let boundary = UUID().uuidString
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = config.timeout

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(audioData)
        body.append("\r\n".data(using: .utf8)!)

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"model\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(apiTranscriptionModel)\r\n".data(using: .utf8)!)

        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.apiFailed(enrichedAPIError(statusCode: statusCode, body: errorBody))
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let text = json?["text"] as? String else {
            throw TranscriptionError.apiFailed("Invalid response format")
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Send audio as base64 via /chat/completions with input_audio content (OpenRouter, Gemini, etc.)
    private func sendToChatCompletionsAPI(audioData: Data) async throws -> String {
        guard let config = apiProviderConfig else {
            throw TranscriptionError.modelNotLoaded
        }

        let url = URL(string: "\(config.baseURL)/chat/completions")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = config.timeout

        let base64Audio = audioData.base64EncodedString()

        let body: [String: Any] = [
            "model": apiTranscriptionModel,
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "text",
                            "text": apiTranscriptionPrompt
                        ],
                        [
                            "type": "input_audio",
                            "input_audio": [
                                "data": base64Audio,
                                "format": "wav"
                            ]
                        ]
                    ]
                ]
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.apiFailed(enrichedAPIError(statusCode: statusCode, body: errorBody))
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let choices = json?["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else {
            throw TranscriptionError.apiFailed("Invalid chat completions response format")
        }

        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - AssemblyAI

    /// Upload audio and poll for transcription result via AssemblyAI v2 API
    private func sendToAssemblyAI(audioData: Data) async throws -> String {
        guard let config = apiProviderConfig else {
            throw TranscriptionError.modelNotLoaded
        }

        let uploadURL = try await assemblyAIUpload(audioData: audioData, config: config)
        let transcriptID = try await assemblyAICreateTranscript(audioURL: uploadURL, config: config)
        return try await assemblyAIPollTranscript(id: transcriptID, config: config)
    }

    /// POST audio data to AssemblyAI /v2/upload, returns the upload_url
    private func assemblyAIUpload(audioData: Data, config: LLMProviderConfig) async throws -> String {
        guard let url = URL(string: "\(config.baseURL)/v2/upload") else {
            throw TranscriptionError.apiFailed("Invalid AssemblyAI base URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(config.apiKey, forHTTPHeaderField: "authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = audioData
        request.timeoutInterval = config.timeout

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.apiFailed(enrichedAPIError(statusCode: statusCode, body: errorBody, context: "AssemblyAI upload failed"))
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let uploadURL = json?["upload_url"] as? String else {
            throw TranscriptionError.apiFailed("AssemblyAI upload response missing upload_url")
        }
        return uploadURL
    }

    /// POST to /v2/transcript to create a transcription job, returns the transcript ID
    private func assemblyAICreateTranscript(audioURL: String, config: LLMProviderConfig) async throws -> String {
        guard let url = URL(string: "\(config.baseURL)/v2/transcript") else {
            throw TranscriptionError.apiFailed("Invalid AssemblyAI base URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(config.apiKey, forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = config.timeout

        var body: [String: Any] = [
            "audio_url": audioURL,
            "language_detection": assemblyAILanguageDetection,
        ]

        // speech_models is a priority-ordered array; the API tries each in order
        if assemblyAISpeechModel == "universal-3-pro" {
            body["speech_models"] = ["universal-3-pro", "universal-2"]
        } else {
            body["speech_models"] = ["universal-2"]
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.apiFailed(enrichedAPIError(statusCode: statusCode, body: errorBody, context: "AssemblyAI transcript creation failed"))
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let transcriptID = json?["id"] as? String else {
            throw TranscriptionError.apiFailed("AssemblyAI transcript response missing id")
        }
        return transcriptID
    }

    /// Poll GET /v2/transcript/{id} until status is "completed" or "error"
    private func assemblyAIPollTranscript(id: String, config: LLMProviderConfig) async throws -> String {
        guard let url = URL(string: "\(config.baseURL)/v2/transcript/\(id)") else {
            throw TranscriptionError.apiFailed("Invalid AssemblyAI base URL")
        }
        let maxAttempts = 60
        let pollInterval: UInt64 = 1_000_000_000 // 1 second

        for _ in 0..<maxAttempts {
            try Task.checkCancellation()

            var request = URLRequest(url: url)
            request.setValue(config.apiKey, forHTTPHeaderField: "authorization")
            request.timeoutInterval = config.timeout

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
                throw TranscriptionError.apiFailed(enrichedAPIError(statusCode: statusCode, body: errorBody, context: "AssemblyAI poll failed"))
            }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let status = json?["status"] as? String

            switch status {
            case "completed":
                guard let text = json?["text"] as? String else {
                    throw TranscriptionError.apiFailed("AssemblyAI completed but no text in response")
                }
                return text.trimmingCharacters(in: .whitespacesAndNewlines)

            case "error":
                let errorMsg = json?["error"] as? String ?? "Unknown transcription error"
                throw TranscriptionError.apiFailed("AssemblyAI transcription error: \(errorMsg)")

            default:
                try await Task.sleep(nanoseconds: pollInterval)
                continue
            }
        }

        throw TranscriptionError.apiFailed("AssemblyAI transcription timed out after \(maxAttempts) seconds")
    }

    private func encodeWAV(buffers: [AVAudioPCMBuffer]) -> Data {
        var allSamples: [Float] = []
        var sampleRate: Double = 16000

        for buffer in buffers {
            guard let channelData = buffer.floatChannelData else { continue }
            sampleRate = buffer.format.sampleRate
            let frames = Int(buffer.frameLength)
            let ptr = UnsafeBufferPointer(start: channelData[0], count: frames)
            allSamples.append(contentsOf: ptr)
        }

        guard !allSamples.isEmpty else { return Data() }

        // Convert Float samples to 16-bit PCM
        let pcmData = allSamples.withUnsafeBufferPointer { samples in
            var data = Data(capacity: samples.count * 2)
            for sample in samples {
                let clamped = max(-1.0, min(1.0, sample))
                var int16 = Int16(clamped * Float(Int16.max))
                data.append(Data(bytes: &int16, count: 2))
            }
            return data
        }

        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)

        var wav = Data()
        wav.append("RIFF".data(using: .ascii)!)
        var chunkSize = UInt32(36 + dataSize)
        wav.append(Data(bytes: &chunkSize, count: 4))
        wav.append("WAVE".data(using: .ascii)!)
        wav.append("fmt ".data(using: .ascii)!)
        var subchunk1Size: UInt32 = 16
        wav.append(Data(bytes: &subchunk1Size, count: 4))
        var audioFormat: UInt16 = 1 // PCM
        wav.append(Data(bytes: &audioFormat, count: 2))
        var numChannels = channels
        wav.append(Data(bytes: &numChannels, count: 2))
        var sr = UInt32(sampleRate)
        wav.append(Data(bytes: &sr, count: 4))
        var br = byteRate
        wav.append(Data(bytes: &br, count: 4))
        var ba = blockAlign
        wav.append(Data(bytes: &ba, count: 2))
        var bps = bitsPerSample
        wav.append(Data(bytes: &bps, count: 2))
        wav.append("data".data(using: .ascii)!)
        var ds = dataSize
        wav.append(Data(bytes: &ds, count: 4))
        wav.append(pcmData)

        return wav
    }

    /// Public access for test recording in settings UI
    func encodeWAVForTest(buffers: [AVAudioPCMBuffer]) -> Data {
        encodeWAV(buffers: buffers)
    }

    // MARK: - Test

    /// Test the API transcription with a short audio recording. Returns the transcribed text or throws.
    func testAPITranscription(audioData: Data, config: LLMProviderConfig, model: String, format: TranscriptionAPIFormat, prompt: String, assemblyAISpeechModel: String = "universal-3-pro", assemblyAILanguageDetection: Bool = true) async throws -> String {
        // Temporarily set config for the test
        let savedConfig = apiProviderConfig
        let savedModel = apiTranscriptionModel
        let savedFormat = apiFormat
        let savedPrompt = apiTranscriptionPrompt
        let savedAssemblyModel = self.assemblyAISpeechModel
        let savedAssemblyLangDetect = self.assemblyAILanguageDetection

        apiProviderConfig = config
        apiTranscriptionModel = model
        apiFormat = format
        apiTranscriptionPrompt = prompt
        self.assemblyAISpeechModel = assemblyAISpeechModel
        self.assemblyAILanguageDetection = assemblyAILanguageDetection

        defer {
            apiProviderConfig = savedConfig
            apiTranscriptionModel = savedModel
            apiFormat = savedFormat
            apiTranscriptionPrompt = savedPrompt
            self.assemblyAISpeechModel = savedAssemblyModel
            self.assemblyAILanguageDetection = savedAssemblyLangDetect
        }

        switch format {
        case .whisper:
            return try await sendToWhisperAPI(audioData: audioData, filename: "test.wav")
        case .chatCompletions:
            return try await sendToChatCompletionsAPI(audioData: audioData)
        case .assemblyAI:
            return try await sendToAssemblyAI(audioData: audioData)
        }
    }

    /// Test transcription with the currently active local engine. Returns the transcribed text or throws.
    func testLocalTranscription(buffers: sending [AVAudioPCMBuffer]) async throws -> String {
        switch activeEngine {
        case .fluidAudio:
            return try await transcribeWithFluidAudio(buffers: buffers)
        case .appleSpeech:
            return try await appleSpeechActor.transcribe(buffers: buffers)
        case .tinyASR:
            return try await transcribeWithTinyASR(buffers: buffers)
        case .apiProvider, nil:
            throw TranscriptionError.modelNotLoaded
        }
    }

    // MARK: - Private

    private func transcribeWithFluidAudio(buffers: [AVAudioPCMBuffer]) async throws -> String {
        let samples = extractSamples(from: buffers)
        guard !samples.isEmpty else {
            throw TranscriptionError.recordingEmpty
        }

        let durationSeconds = Double(samples.count) / 16000.0
        if durationSeconds < 0.5 {
            throw TranscriptionError.recordingEmpty
        }

        guard let parakeetBridge else { throw TranscriptionError.modelNotLoaded }
        return try await parakeetBridge.transcribe(samples: samples)
    }

    private func transcribeWithTinyASR(buffers: [AVAudioPCMBuffer]) async throws -> String {
        // If a live session was running during the recording, its result is already (almost) done.
        if streamContinuation != nil {
            let streamed = await finishStreaming()
            if let streamed, !streamed.isEmpty { return streamed }
            print("TinyASR: streaming produced no text, falling back to full-recording pass")
        }

        let samples = extractSamples(from: buffers)
        guard !samples.isEmpty else {
            throw TranscriptionError.recordingEmpty
        }
        if Double(samples.count) / 16000.0 < 0.5 {
            throw TranscriptionError.recordingEmpty
        }
        return try await tinyASRActor.transcribe(samples: samples, languages: TinyASRModel.languages)
    }

    // MARK: - Streaming (TinyASR)

    /// True when the active engine can recognize while the user is still speaking.
    var supportsStreaming: Bool { activeEngine == .tinyASR }

    /// Apple Speech and Parakeet transcribe the finished recording, but still show a live preview while recording.
    var supportsLivePreview: Bool { activeEngine == .appleSpeech || activeEngine == .fluidAudio }

    /// True when the widget can show text while the user speaks.
    var showsLiveText: Bool { Self.liveTextEnabled && (supportsStreaming || supportsLivePreview) }

    /// User setting: show text while speaking. Off means the final text appears only when recording stops.
    static let liveTextKey = "liveTranscription"
    static var liveTextEnabled: Bool {
        UserDefaults.standard.object(forKey: liveTextKey) as? Bool ?? true
    }

    /// Starts a live recognition session. Call before audio capture starts; then pass every captured
    /// buffer to `feedStreaming(_:)` and call `transcribe(buffers:)` as usual when recording ends.
    func beginStreaming() async {
        if supportsLivePreview { await beginLivePreview(); return }
        guard supportsStreaming else { return }
        // Reset local state only: the actor's beginStream() discards any earlier session itself, and an
        // unordered cancel task here could otherwise land after the new session starts.
        streamContinuation?.finish()
        streamFeederTask?.cancel()
        streamContinuation = nil
        streamFeederTask = nil
        streamResampler = nil
        do {
            try await tinyASRActor.beginStream(languages: TinyASRModel.languages)
        } catch {
            print("TinyASR: streaming unavailable: \(error.localizedDescription)")
            return
        }

        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        streamResampler = StreamingResampler()
        streamContinuation = continuation
        livePartialText = nil

        // Pushes are serialized here, off the audio path; the actor does the heavy lifting.
        streamFeederTask = Task { [tinyASRActor] in
            for await samples in stream {
                if let text = await tinyASRActor.push(samples) {
                    await MainActor.run { [weak self] in
                        guard let self, self.streamContinuation != nil else { return }
                        self.livePartialText = text.isEmpty ? nil : text
                    }
                }
            }
        }
    }

    /// Feed one captured microphone buffer (any sample rate) into the live session.
    func feedStreaming(_ buffer: SendableAudioBuffer) {
        if let appleLiveSession { appleLiveSession.append(buffer.buffer); return }
        if let parakeetPreview {
            let samples = parakeetPreview.resampler.convert(buffer.buffer)
            if !samples.isEmpty { parakeetPreview.samples.append(contentsOf: samples) }
            return
        }
        guard let streamResampler, let streamContinuation else { return }
        let samples = streamResampler.convert(buffer.buffer)
        if !samples.isEmpty { streamContinuation.yield(samples) }
    }

    /// Ends the live session and returns the final text (with paragraph breaks, if enabled).
    func finishStreaming() async -> String? {
        guard let continuation = streamContinuation else { return nil }
        continuation.finish()
        await streamFeederTask?.value
        streamContinuation = nil
        streamFeederTask = nil
        streamResampler = nil
        let text = await tinyASRActor.finishStream()
        livePartialText = nil
        return text
    }

    /// Drops a live session without producing text (recording cancelled or failed to start).
    func cancelStreaming() {
        appleLiveSession?.cancel()
        appleLiveSession = nil
        parakeetPreview?.isActive = false
        parakeetPreview = nil
        parakeetPreviewTask = nil
        streamContinuation?.finish()
        streamContinuation = nil
        streamFeederTask?.cancel()
        streamFeederTask = nil
        streamResampler = nil
        livePartialText = nil
        Task { [tinyASRActor] in await tinyASRActor.cancelStream() }
    }

    // MARK: - Live preview (Apple Speech, Parakeet)

    private func beginLivePreview() async {
        cancelStreaming()
        livePartialText = nil
        switch activeEngine {
        case .appleSpeech:
            appleLiveSession = await appleSpeechActor.makeLiveSession { [weak self] text in
                Task { @MainActor in
                    guard let self, self.appleLiveSession != nil else { return }
                    self.livePartialText = text.isEmpty ? nil : text
                }
            }
        case .fluidAudio:
            guard let bridge = parakeetBridge else { return }
            let state = ParakeetPreviewState()
            parakeetPreview = state
            parakeetPreviewTask = Task { @MainActor [weak self] in
                // Re-transcribes the most recent audio every ~1.2 s; Parakeet is far faster than real time.
                let window = 30 * 16_000
                var lastCount = 0
                while state.isActive {
                    try? await Task.sleep(for: .milliseconds(1200))
                    guard state.isActive else { break }
                    let count = state.samples.count
                    guard count - lastCount >= 8_000 else { continue } // at least 0.5 s of new audio
                    lastCount = count
                    let slice = Array(state.samples.suffix(window))
                    guard let text = try? await bridge.transcribe(samples: slice), state.isActive else { continue }
                    self?.livePartialText = text.isEmpty ? nil : text
                }
            }
        default:
            break
        }
    }

    /// Stops the live preview and waits for any in-flight preview pass, so it cannot overlap the final transcription.
    private func endLivePreview() async {
        appleLiveSession?.cancel()
        appleLiveSession = nil
        parakeetPreview?.isActive = false
        parakeetPreview = nil
        let task = parakeetPreviewTask
        parakeetPreviewTask = nil
        await task?.value
        livePartialText = nil
    }

    private func detectLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }

    private func extractSamples(from buffers: [AVAudioPCMBuffer]) -> [Float] {
        var allSamples: [Float] = []

        for buffer in buffers {
            guard let channelData = buffer.floatChannelData else { continue }
            let frames = Int(buffer.frameLength)
            let ptr = UnsafeBufferPointer(start: channelData[0], count: frames)
            allSamples.append(contentsOf: ptr)
        }

        guard !allSamples.isEmpty, let firstBuffer = buffers.first else {
            return []
        }

        let sourceSampleRate = firstBuffer.format.sampleRate

        if sourceSampleRate == 16000 {
            return allSamples
        }

        do {
            return try AudioResampling.resample(allSamples, from: sourceSampleRate)
        } catch {
            print("Resampling failed: \(error.localizedDescription), falling back to raw samples")
            return allSamples
        }
    }
}


/// Shared between the capture callback and the Parakeet preview loop; both run on the main actor.
@MainActor
final class ParakeetPreviewState {
    let resampler = StreamingResampler()
    var samples: [Float] = []
    var isActive = true
}
