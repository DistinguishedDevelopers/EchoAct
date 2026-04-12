import Carbon
import AppKit

@MainActor
@Observable
final class HotkeyService {
    struct RegisteredHotkey {
        let id: UInt32
        let mode: String
        let activationMode: ActivationMode
        var hotkeyRef: EventHotKeyRef?
    }

    struct ModifierOnlyHotkey {
        let mode: String
        let keyCode: UInt32
        let activationMode: ActivationMode
    }

    var registeredHotkeys: [UInt32: RegisteredHotkey] = [:]
    var onHotkeyDown: ((String) -> Void)?
    var onHotkeyUp: ((String) -> Void)?

    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    // Modifier-only hotkey tracking
    // These are nonisolated(unsafe) because they're accessed from the CGEventTap callback
    private nonisolated(unsafe) var modifierOnlyHotkeys: [ModifierOnlyHotkey] = []
    private nonisolated(unsafe) var modifierEventTap: CFMachPort?
    private nonisolated(unsafe) var modifierRunLoopSource: CFRunLoopSource?
    private nonisolated(unsafe) var modifierDownKeyCode: UInt32? = nil
    private nonisolated(unsafe) var otherKeyPressed = false
    private nonisolated(unsafe) var modifierDownTime: CFAbsoluteTime = 0
    private nonisolated(unsafe) var activeModifierMode: String? = nil

    func registerHotkeys(from settings: SettingsService) {
        unregisterAll()

        for (mode, config) in settings.hotkeyBindings {
            if config.binding.isModifierOnly {
                modifierOnlyHotkeys.append(ModifierOnlyHotkey(
                    mode: mode,
                    keyCode: config.binding.keyCode,
                    activationMode: config.activationMode
                ))
            } else {
                register(mode: mode, binding: config.binding, activationMode: config.activationMode)
            }
        }

        for action in settings.customActions {
            guard action.hotkey.keyCode != 0 || action.hotkey.modifiers.rawValue != 0 else { continue }
            if action.hotkey.isModifierOnly {
                modifierOnlyHotkeys.append(ModifierOnlyHotkey(
                    mode: action.id.uuidString,
                    keyCode: action.hotkey.keyCode,
                    activationMode: action.activationMode
                ))
            } else {
                register(mode: action.id.uuidString, binding: action.hotkey, activationMode: action.activationMode)
            }
        }

        installEventHandler()

        if !modifierOnlyHotkeys.isEmpty {
            installModifierEventTap()
        }
    }

    func unregisterAll() {
        for (_, hotkey) in registeredHotkeys {
            if let ref = hotkey.hotkeyRef {
                UnregisterEventHotKey(ref)
            }
        }
        registeredHotkeys.removeAll()
        modifierOnlyHotkeys.removeAll()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
        removeModifierEventTap()
    }

    // MARK: - Standard hotkey registration

    private func register(mode: String, binding: HotkeyBinding, activationMode: ActivationMode) {
        let id = nextID
        nextID += 1

        var hotkeyRef: EventHotKeyRef?
        let hotkeyID = EventHotKeyID(signature: OSType(0x474F5652), id: id)  // "GOVR"
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            hotkeyID,
            GetApplicationEventTarget(),
            0,
            &hotkeyRef
        )

        if status == noErr {
            registeredHotkeys[id] = RegisteredHotkey(
                id: id, mode: mode, activationMode: activationMode, hotkeyRef: hotkeyRef
            )
        }
    }

    private func installEventHandler() {
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]

        let this = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                let service = Unmanaged<HotkeyService>.fromOpaque(userData).takeUnretainedValue()

                var hotkeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                  EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hotkeyID)

                let eventKind = GetEventKind(event)
                Task { @MainActor in
                    guard let hotkey = service.registeredHotkeys[hotkeyID.id] else { return }
                    if eventKind == UInt32(kEventHotKeyPressed) {
                        service.onHotkeyDown?(hotkey.mode)
                    } else if eventKind == UInt32(kEventHotKeyReleased) {
                        if hotkey.activationMode == .pushToTalk {
                            service.onHotkeyUp?(hotkey.mode)
                        }
                    }
                }
                return noErr
            },
            eventTypes.count,
            &eventTypes,
            this,
            &eventHandler
        )
    }

    // MARK: - Modifier-only hotkey via CGEventTap

    private func installModifierEventTap() {
        let this = Unmanaged.passUnretained(self).toOpaque()
        let mask = CGEventMask(
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue)
        )

        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passRetained(event) }
                let service = Unmanaged<HotkeyService>.fromOpaque(userInfo).takeUnretainedValue()

                if type == .flagsChanged {
                    service.handleFlagsChanged(event)
                } else if type == .keyDown {
                    // Any regular key pressed — invalidate modifier-only detection
                    service.otherKeyPressed = true
                }

                return Unmanaged.passRetained(event)
            },
            userInfo: this
        )

        guard let tap else {
            print("Failed to create modifier event tap")
            return
        }

        modifierEventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        modifierRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func removeModifierEventTap() {
        if let tap = modifierEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = modifierRunLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
            modifierEventTap = nil
            modifierRunLoopSource = nil
        }
        modifierDownKeyCode = nil
        otherKeyPressed = false
        activeModifierMode = nil
    }

    private nonisolated func handleFlagsChanged(_ event: CGEvent) {
        let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))

        // Is this a modifier key we care about?
        guard HotkeyBinding.allModifierKeyCodes.contains(keyCode) else { return }

        // Check if this modifier key is going down or up by examining flags
        let isDown = isModifierKeyDown(event: event, keyCode: keyCode)

        if isDown {
            // Modifier key pressed
            if modifierDownKeyCode == nil {
                modifierDownKeyCode = keyCode
                otherKeyPressed = false
                modifierDownTime = CFAbsoluteTimeGetCurrent()

                // Fire onHotkeyDown for push-to-talk
                let matchingHotkey = modifierOnlyHotkeys.first { $0.keyCode == keyCode }
                if let hotkey = matchingHotkey {
                    Task { @MainActor [weak self] in
                        self?.activeModifierMode = hotkey.mode
                        self?.onHotkeyDown?(hotkey.mode)
                    }
                }
            }
        } else {
            // Modifier key released
            if modifierDownKeyCode == keyCode {
                let held = modifierDownKeyCode
                let wasOtherKeyPressed = otherKeyPressed
                modifierDownKeyCode = nil

                guard let heldKeyCode = held, !wasOtherKeyPressed else {
                    // Key-up for push-to-talk even if other key was pressed
                    if let mode = activeModifierMode {
                        let activationMode = modifierOnlyHotkeys.first { $0.keyCode == keyCode }?.activationMode
                        if activationMode == .pushToTalk {
                            Task { @MainActor [weak self] in
                                self?.onHotkeyUp?(mode)
                                self?.activeModifierMode = nil
                            }
                        }
                    }
                    return
                }

                // Find matching modifier-only hotkey
                if let hotkey = modifierOnlyHotkeys.first(where: { $0.keyCode == heldKeyCode }) {
                    if hotkey.activationMode == .pushToTalk {
                        Task { @MainActor [weak self] in
                            self?.onHotkeyUp?(hotkey.mode)
                            self?.activeModifierMode = nil
                        }
                    }
                    // For toggle mode, onHotkeyDown already fired
                }
            }
        }
    }

    /// Determine if a modifier key is going down or up based on CGEvent flags
    private nonisolated func isModifierKeyDown(event: CGEvent, keyCode: UInt32) -> Bool {
        let flags = event.flags
        switch keyCode {
        case 54, 55: // Command keys
            return flags.contains(.maskCommand)
        case 58, 61: // Option keys
            return flags.contains(.maskAlternate)
        case 59, 62: // Control keys
            return flags.contains(.maskControl)
        case 56, 60: // Shift keys
            return flags.contains(.maskShift)
        default:
            return false
        }
    }
}
