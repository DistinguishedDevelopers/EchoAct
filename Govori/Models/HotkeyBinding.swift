import Foundation
import Carbon

struct KeyModifiers: OptionSet, Codable, Sendable {
    let rawValue: UInt32

    static let control = KeyModifiers(rawValue: UInt32(controlKey))
    static let option  = KeyModifiers(rawValue: UInt32(optionKey))
    static let command = KeyModifiers(rawValue: UInt32(cmdKey))
    static let shift   = KeyModifiers(rawValue: UInt32(shiftKey))
}

struct HotkeyBinding: Codable, Sendable {
    var keyCode: UInt32
    var modifiers: KeyModifiers
    /// When true, this hotkey triggers on a lone modifier key press (no regular key needed).
    /// keyCode stores the specific modifier keyCode (e.g. 54 for Right Command).
    var isModifierOnly: Bool = false

    var carbonModifiers: UInt32 { modifiers.rawValue }

    // Well-known modifier key codes
    static let keyCodeRightCommand: UInt32 = 54
    static let keyCodeLeftCommand: UInt32 = 55
    static let keyCodeRightOption: UInt32 = 61
    static let keyCodeLeftOption: UInt32 = 58
    static let keyCodeRightControl: UInt32 = 62
    static let keyCodeLeftControl: UInt32 = 59
    static let keyCodeRightShift: UInt32 = 60
    static let keyCodeLeftShift: UInt32 = 56

    static let modifierKeyNames: [UInt32: String] = [
        54: "Right ⌘",
        55: "Left ⌘",
        61: "Right ⌥",
        58: "Left ⌥",
        62: "Right ⌃",
        59: "Left ⌃",
        60: "Right ⇧",
        56: "Left ⇧",
    ]

    static let allModifierKeyCodes: Set<UInt32> = [54, 55, 61, 58, 62, 59, 60, 56]
}
