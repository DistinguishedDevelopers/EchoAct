import AVFoundation
import CoreAudio
import AudioToolbox
import Observation

@Observable
final class AudioCaptureService: @unchecked Sendable {
    @MainActor var isRecording = false
    @MainActor var audioLevel: Float = 0
    /// Enough samples to fill the widest level display (the widget and onboarding bubble stretch bars across their width).
    static let levelHistoryCount = 100
    @MainActor var audioLevelHistory: [Float] = Array(repeating: 0, count: AudioCaptureService.levelHistoryCount)
    @MainActor var availableDevices: [AVCaptureDevice] = []

    /// The unique ID of the selected input device, or nil for system default.
    nonisolated(unsafe) var selectedInputDeviceID: String?

    // Use nonisolated(unsafe) since AVAudioEngine is not Sendable
    // This is safe because we only access it from the audio engine's callback queue
    private nonisolated(unsafe) var engine: AVAudioEngine?
    private nonisolated(unsafe) var bufferContinuation: AsyncStream<SendableAudioBuffer>.Continuation?
    private nonisolated(unsafe) var _collectedBuffers: [AVAudioPCMBuffer] = []
    private let bufferLock = NSLock()
    private let desiredSampleRate: Double = 16000

    nonisolated init() {
        // Empty initializer - properties have default values
    }

    @MainActor
    func refreshDevices() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone],
            mediaType: .audio,
            position: .unspecified
        )
        availableDevices = discovery.devices
    }

    func startRecording() -> AsyncStream<SendableAudioBuffer> {
        // Clean up any existing recording first
        Task { @MainActor in
            if self.isRecording {
                print("⚠️ Already recording, stopping previous session first")
            }
        }
        
        let (stream, continuation) = AsyncStream<SendableAudioBuffer>.makeStream()
        self.bufferContinuation = continuation
        
        let audioEngine = AVAudioEngine()
        self.engine = audioEngine

        // Clear previously collected buffers
        bufferLock.lock()
        _collectedBuffers = []
        bufferLock.unlock()

        // Set specific input device if selected
        if let deviceUID = selectedInputDeviceID,
           let audioDeviceID = Self.coreAudioDeviceID(forUID: deviceUID) {
            let inputNode = audioEngine.inputNode
            if let audioUnit = inputNode.audioUnit {
                var deviceID = audioDeviceID
                AudioUnitSetProperty(
                    audioUnit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &deviceID,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
            }
        }
        
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        
        print("🎙️ Audio input format:")
        print("   Sample rate: \(format.sampleRate)Hz")
        print("   Channels: \(format.channelCount)")
        print("   Format: \(format.commonFormat.rawValue)")

        var bufferCount = 0
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            bufferCount += 1
            if bufferCount == 1 || bufferCount % 10 == 0 {
                let level = self?.calculateRMS(buffer: buffer) ?? 0
                print("   Buffer #\(bufferCount): \(buffer.frameLength) frames, RMS: \(level)")
            }

            // Copy the buffer — the original is only valid within this callback scope
            // and its memory may be recycled by the audio engine for the next callback.
            guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return }
            copy.frameLength = buffer.frameLength
            if let src = buffer.floatChannelData, let dst = copy.floatChannelData {
                for ch in 0..<Int(buffer.format.channelCount) {
                    memcpy(dst[ch], src[ch], Int(buffer.frameLength) * MemoryLayout<Float>.size)
                }
            }

            // Collect buffer in thread-safe storage (no actor scheduling needed)
            self?.bufferLock.lock()
            self?._collectedBuffers.append(copy)
            self?.bufferLock.unlock()

            let sendable = SendableAudioBuffer(buffer: copy)
            self?.bufferContinuation?.yield(sendable)
            
            let level = self?.calculateRMS(buffer: buffer) ?? 0
            Task { @MainActor [weak self] in
                self?.audioLevel = level
                self?.audioLevelHistory.append(level)
                if (self?.audioLevelHistory.count ?? 0) > AudioCaptureService.levelHistoryCount {
                    self?.audioLevelHistory.removeFirst()
                }
            }
        }

        do {
            try audioEngine.start()
            Task { @MainActor in
                self.isRecording = true
            }
            print("🎙️ Audio engine started successfully")
        } catch {
            print("❌ AudioCaptureService: Failed to start engine: \(error)")
            print("   Error code: \(error.localizedDescription)")
            if let nsError = error as NSError? {
                print("   Domain: \(nsError.domain), Code: \(nsError.code)")
            }
            bufferContinuation?.finish()
            Task { @MainActor in
                self.isRecording = false
            }
        }

        return stream
    }

    func stopRecording() {
        Task { @MainActor in
            guard self.isRecording else { return }
            print("🛑 Stopping audio recording")
        }
        
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        
        bufferContinuation?.finish()
        bufferContinuation = nil
        
        Task { @MainActor in
            self.isRecording = false
            self.audioLevel = 0
            self.audioLevelHistory = Array(repeating: 0, count: AudioCaptureService.levelHistoryCount)
        }
    }

    /// Returns all audio buffers collected during the last recording session.
    /// Thread-safe — call after stopRecording().
    nonisolated func drainBuffers() -> [AVAudioPCMBuffer] {
        bufferLock.lock()
        let buffers = _collectedBuffers
        _collectedBuffers = []
        bufferLock.unlock()
        if !buffers.isEmpty {
            let totalFrames = buffers.reduce(0) { $0 + Int($1.frameLength) }
            let sampleRate = buffers[0].format.sampleRate
            let duration = Double(totalFrames) / sampleRate
            print("📦 Drained \(buffers.count) buffers (\(String(format: "%.1f", duration))s of audio)")
        }
        return buffers
    }

    /// Convert an AVCaptureDevice uniqueID to a CoreAudio AudioDeviceID.
    private nonisolated static func coreAudioDeviceID(forUID uid: String) -> AudioDeviceID? {
        var propAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propAddress, 0, nil, &dataSize) == noErr else {
            return nil
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propAddress, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return nil
        }

        for deviceID in deviceIDs {
            var uidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceUID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfUID: CFString = "" as CFString
            var uidSize = UInt32(MemoryLayout<CFString>.size)
            guard AudioObjectGetPropertyData(deviceID, &uidAddress, 0, nil, &uidSize, &cfUID) == noErr else {
                continue
            }
            if cfUID as String == uid {
                return deviceID
            }
        }
        return nil
    }

    private nonisolated func calculateRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<frames {
            let sample = channelData[0][i]
            sum += sample * sample
        }
        return sqrt(sum / Float(max(frames, 1)))
    }
}
