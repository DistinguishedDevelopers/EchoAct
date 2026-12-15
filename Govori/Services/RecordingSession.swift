import AVFoundation

@MainActor
final class RecordingSession {
    struct Result {
        let buffers: [AVAudioPCMBuffer]
        let duration: TimeInterval
    }

    private let audio: AudioCaptureService
    private let permissions: PermissionService
    private var startTime: Date?
    private var consumerTask: Task<Void, Never>?

    init(audio: AudioCaptureService, permissions: PermissionService) {
        self.audio = audio
        self.permissions = permissions
    }

    /// Checks/requests mic permission then starts audio capture.
    /// Returns false (and opens Settings) if permission is denied.
    /// `onBuffer` (optional) receives every captured buffer live, for streaming recognition.
    func start(onBuffer: (@MainActor (SendableAudioBuffer) -> Void)? = nil) async -> Bool {
        let authStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        print("🎤 AVCaptureDevice authorization status: \(authStatus.rawValue) (\(authStatus))")

        if authStatus == .notDetermined {
            print("ℹ️ Microphone permission not yet requested, requesting now...")
            await permissions.requestMicrophone()
        } else {
            permissions.checkMicrophone()
        }

        guard permissions.microphoneGranted else {
            print("❌ Microphone permission denied, opening settings")
            permissions.openMicrophoneSettings()
            return false
        }

        startTime = Date()
        let stream = audio.startRecording()
        consumerTask = Task {
            // Consume stream to keep it flowing; buffers are collected in
            // AudioCaptureService via thread-safe lock (no @MainActor needed)
            for await buffer in stream {
                onBuffer?(buffer)
            }
        }
        return true
    }

    /// Stops audio capture and returns collected buffers with recording duration.
    /// Returns nil if audio was not recording.
    func finish() async -> Result? {
        guard audio.isRecording else { return nil }
        audio.stopRecording()
        let duration = Date().timeIntervalSince(startTime ?? Date())
        await consumerTask?.value
        consumerTask = nil
        return Result(buffers: audio.drainBuffers(), duration: duration)
    }
}
