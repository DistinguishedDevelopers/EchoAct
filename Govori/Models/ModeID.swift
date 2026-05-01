import Foundation

/// Typed identifier for a recording/processing mode. Replaces raw String mode IDs throughout
/// the coordinator so string matching only happens once at the hotkey boundary.
enum ModeID {
    case dictation
    case quickAction
    case quickClipboard
    case appleTranslate
    case custom(CustomAction)
}

extension ModeID: Hashable {
    static func == (lhs: ModeID, rhs: ModeID) -> Bool {
        switch (lhs, rhs) {
        case (.dictation, .dictation), (.quickAction, .quickAction),
             (.quickClipboard, .quickClipboard), (.appleTranslate, .appleTranslate):
            return true
        case (.custom(let a), .custom(let b)):
            return a.id == b.id
        default:
            return false
        }
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case .dictation:            hasher.combine(0)
        case .quickAction:          hasher.combine(1)
        case .quickClipboard:       hasher.combine(2)
        case .appleTranslate:       hasher.combine(3)
        case .custom(let action):   hasher.combine(4); hasher.combine(action.id)
        }
    }
}

extension ModeID {
    /// Single place where a raw hotkey string is converted to a typed ModeID.
    @MainActor
    static func resolve(from string: String, settings: SettingsService) -> ModeID? {
        switch string {
        case "dictation":       return .dictation
        case "quickAction":     return .quickAction
        case "quickClipboard":  return .quickClipboard
        case "appleTranslate":  return .appleTranslate
        default:
            guard let action = settings.customActions.first(where: { $0.id.uuidString == string }) else {
                return nil
            }
            return .custom(action)
        }
    }

    @MainActor
    func activationMode(settings: SettingsService) -> ActivationMode {
        if case .custom(let action) = self { return action.activationMode }
        return settings.hotkeyBindings[stringID]?.activationMode ?? .pushToTalk
    }

    var stringID: String {
        switch self {
        case .dictation:            return "dictation"
        case .quickAction:          return "quickAction"
        case .quickClipboard:       return "quickClipboard"
        case .appleTranslate:       return "appleTranslate"
        case .custom(let action):   return action.id.uuidString
        }
    }

    var needsRecording: Bool {
        switch self {
        case .quickClipboard:           return false
        case .custom(let action):       return action.needsRecording
        default:                        return true
        }
    }

    var handler: any ModeHandler {
        switch self {
        case .dictation:            return DictationHandler()
        case .quickAction:          return QuickActionHandler()
        case .quickClipboard:       return QuickActionHandler()
        case .appleTranslate:       return AppleTranslateHandler()
        case .custom(let action):   return CustomActionHandler(action: action)
        }
    }
}
