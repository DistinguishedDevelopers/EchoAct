import AVFoundation
import AppKit

/// Reads text aloud with the system speech synthesizer (offline, no download needed for the basic voices).
@MainActor
final class SpeechReader: NSObject {
    static let shared = SpeechReader()

    /// Speech rate for "slow"; normal uses the system default rate.
    static let slowRate: Float = 0.36

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Speaks `text`, replacing anything already being read. `voiceID` nil/unknown picks the best English voice.
    func speak(_ text: String, slow: Bool = false, voiceID: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        stop()
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = Self.resolveVoice(identifier: voiceID)
        utterance.rate = slow ? Self.slowRate : AVSpeechUtteranceDefaultSpeechRate
        print("🔊 Read aloud: \(trimmed.count) chars, voice \(utterance.voice?.name ?? "nil"), rate \(utterance.rate)")
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    // MARK: - Voices

    /// English voices, best quality first (premium, enhanced, default), then by name.
    static func englishVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("en") }
            // Skip the novelty and old robotic voices (Bad News, Grandpa, Eddy, ...); the regular ones are com.apple.voice.*.
            .filter { !$0.identifier.hasPrefix("com.apple.speech.synthesis.voice.") && !$0.identifier.hasPrefix("com.apple.eloquence.") }
            .sorted { a, b in
                if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
                return a.name < b.name
            }
    }

    /// True when an enhanced or premium English voice is installed.
    static var hasHighQualityEnglishVoice: Bool {
        englishVoices().contains { $0.quality != .default }
    }

    static func resolveVoice(identifier: String?) -> AVSpeechSynthesisVoice? {
        if let identifier, !identifier.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: identifier) { return voice }
        let voices = englishVoices()
        // Among the best-quality voices, prefer US English, then any English.
        guard let bestQuality = voices.first?.quality else { return AVSpeechSynthesisVoice(language: "en-US") }
        let best = voices.filter { $0.quality == bestQuality }
        return best.first { $0.language == "en-US" } ?? best.first
    }

    static func qualityName(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium: "Premium"
        case .enhanced: "Enhanced"
        default: "Standard"
        }
    }

    /// Opens the Accessibility pane in System Settings, where Spoken Content → System voice lets you download voices.
    static func openVoiceSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension SpeechReader: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        print("🔊 Read aloud started")
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        print("🔊 Read aloud finished")
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        print("🔊 Read aloud cancelled")
    }
}
