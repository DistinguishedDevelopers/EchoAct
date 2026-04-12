import Foundation
import AVFoundation

struct SendableAudioBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

enum TranscriptionState: Sendable, Equatable {
    case idle
    case loading
    case ready
    case recording
    case processing
    case error(String)
}

enum TranscriptionMode: String, Codable, Sendable, CaseIterable {
    case dictation
    case translate
    case smartFix
    case custom
}

enum ActivationMode: String, Codable, Sendable {
    case pushToTalk
    case toggle
}

