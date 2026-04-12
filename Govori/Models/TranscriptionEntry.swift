import Foundation
import SwiftData

@Model
final class TranscriptionEntry {
    var id: UUID
    var text: String
    var processedText: String?
    var mode: String
    var customActionName: String?
    var actionDisplayName: String?
    var language: String?
    var duration: TimeInterval
    var timestamp: Date

    /// Resolved display name for the action — uses actionDisplayName if set, falls back to mode name
    var resolvedActionName: String {
        if let actionDisplayName, !actionDisplayName.isEmpty {
            return actionDisplayName
        }
        if let customActionName, !customActionName.isEmpty {
            return customActionName
        }
        return mode.capitalized
    }

    init(
        text: String,
        processedText: String? = nil,
        mode: TranscriptionMode,
        customActionName: String? = nil,
        actionDisplayName: String? = nil,
        language: String? = nil,
        duration: TimeInterval
    ) {
        self.id = UUID()
        self.text = text
        self.processedText = processedText
        self.mode = mode.rawValue
        self.customActionName = customActionName
        self.actionDisplayName = actionDisplayName
        self.language = language
        self.duration = duration
        self.timestamp = Date()
    }
}
