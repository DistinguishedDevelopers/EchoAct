import SwiftUI
import Carbon
import AppKit

struct HotkeyRecorderView: View {
    @Binding var binding: HotkeyBinding
    var onConflict: ((String) -> Void)?
    
    @State private var isRecording = false
    @State private var eventMonitor: Any?
    @State private var flagsMonitor: Any?
    @State private var lastModifierKeyCode: UInt32? = nil
    @State private var modifierOnlyTimer: Task<Void, Never>? = nil

    var body: some View {
        Button(action: startRecording) {
            Text(isRecording ? "Press keys..." : displayString)
                .frame(minWidth: 120)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(isRecording ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .onDisappear {
            stopRecording()
        }
    }

    private var displayString: String {
        if binding.isModifierOnly {
            return HotkeyBinding.modifierKeyNames[binding.keyCode] ?? "Modifier"
        }
        var parts: [String] = []
        if binding.modifiers.contains(.control) { parts.append("\u{2303}") }
        if binding.modifiers.contains(.option) { parts.append("\u{2325}") }
        if binding.modifiers.contains(.shift) { parts.append("\u{21E7}") }
        if binding.modifiers.contains(.command) { parts.append("\u{2318}") }
        parts.append(keyCodeToString(binding.keyCode))
        return parts.joined()
    }
    
    private func startRecording() {
        guard !isRecording else {
            stopRecording()
            return
        }
        
        isRecording = true
        lastModifierKeyCode = nil
        
        // Monitor key down events (modifier + key combos)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Cancel any pending modifier-only detection
            modifierOnlyTimer?.cancel()
            modifierOnlyTimer = nil
            lastModifierKeyCode = nil

            var newModifiers = KeyModifiers()
            if event.modifierFlags.contains(.control) { newModifiers.insert(.control) }
            if event.modifierFlags.contains(.option) { newModifiers.insert(.option) }
            if event.modifierFlags.contains(.shift) { newModifiers.insert(.shift) }
            if event.modifierFlags.contains(.command) { newModifiers.insert(.command) }
            
            guard !newModifiers.isEmpty else { return event }
            
            let newBinding = HotkeyBinding(
                keyCode: UInt32(event.keyCode),
                modifiers: newModifiers,
                isModifierOnly: false
            )
            
            if testHotkeyAvailability(newBinding) {
                binding = newBinding
            } else {
                onConflict?("This hotkey is already in use by another application or system")
            }
            
            stopRecording()
            return nil
        }

        // Monitor flagsChanged to detect modifier-only presses
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            let keyCode = UInt32(event.keyCode)
            guard HotkeyBinding.allModifierKeyCodes.contains(keyCode) else { return event }

            let isDown = isModifierDown(event: event, keyCode: keyCode)

            if isDown {
                // Modifier pressed — remember it, start a timer
                lastModifierKeyCode = keyCode
                modifierOnlyTimer?.cancel()
            } else {
                // Modifier released — if it matches what we tracked, record it
                if keyCode == lastModifierKeyCode {
                    modifierOnlyTimer?.cancel()
                    let name = HotkeyBinding.modifierKeyNames[keyCode] ?? "Modifier"
                    binding = HotkeyBinding(
                        keyCode: keyCode,
                        modifiers: KeyModifiers(),
                        isModifierOnly: true
                    )
                    _ = name // suppress unused warning
                    lastModifierKeyCode = nil
                    stopRecording()
                }
            }

            return event
        }
    }

    private func isModifierDown(event: NSEvent, keyCode: UInt32) -> Bool {
        switch keyCode {
        case 54, 55: return event.modifierFlags.contains(.command)
        case 58, 61: return event.modifierFlags.contains(.option)
        case 59, 62: return event.modifierFlags.contains(.control)
        case 56, 60: return event.modifierFlags.contains(.shift)
        default: return false
        }
    }
    
    private func testHotkeyAvailability(_ binding: HotkeyBinding) -> Bool {
        var testHotkeyRef: EventHotKeyRef?
        let testID = EventHotKeyID(signature: OSType(0x54455354), id: 9999)
        
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            testID,
            GetApplicationEventTarget(),
            0,
            &testHotkeyRef
        )
        
        if let ref = testHotkeyRef {
            UnregisterEventHotKey(ref)
        }
        
        return status == noErr
    }
    
    private func stopRecording() {
        isRecording = false
        modifierOnlyTimer?.cancel()
        modifierOnlyTimer = nil
        lastModifierKeyCode = nil
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if let monitor = flagsMonitor {
            NSEvent.removeMonitor(monitor)
            flagsMonitor = nil
        }
    }

    private func keyCodeToString(_ code: UInt32) -> String {
        let mapping: [UInt32: String] = [
            18: "1", 19: "2", 20: "3", 21: "4", 23: "5",
            22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
            0: "A", 11: "B", 8: "C", 2: "D", 14: "E",
            3: "F", 5: "G", 4: "H", 34: "I", 38: "J",
            40: "K", 37: "L", 46: "M", 45: "N", 31: "O",
            35: "P", 12: "Q", 15: "R", 1: "S", 17: "T",
            32: "U", 9: "V", 13: "W", 7: "X", 16: "Y",
            6: "Z", 49: "Space", 36: "Return", 51: "Delete",
            48: "Tab", 53: "Escape"
        ]
        return mapping[code] ?? "Key\(code)"
    }
}
