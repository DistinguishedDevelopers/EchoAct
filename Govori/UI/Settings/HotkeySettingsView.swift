import SwiftUI

struct HotkeySettingsView: View {
    @Bindable var settings: SettingsService
    @State private var conflictError: String?

    var body: some View {
        Form {
            if let error = conflictError {
                Section {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            
            Section("Built-in Modes") {
                ForEach(["dictation", "appleTranslate", "quickAction", "quickClipboard"], id: \.self) { mode in
                    if var config = settings.hotkeyBindings[mode] {
                        hotkeyRow(
                            label: modeName(mode),
                            binding: config.binding,
                            activationMode: config.activationMode,
                            onBindingChange: { newBinding in
                                config.binding = newBinding
                                settings.hotkeyBindings[mode] = config
                                settings.save()
                                notifyHotkeysChanged()
                            },
                            onModeChange: { newMode in
                                config.activationMode = newMode
                                settings.hotkeyBindings[mode] = config
                                settings.save()
                                notifyHotkeysChanged()
                            }
                        )
                    }
                }
            }

            if !settings.customActions.isEmpty {
                Section("Custom Actions") {
                    ForEach($settings.customActions) { $action in
                        hotkeyRow(
                            label: action.name,
                            binding: action.hotkey,
                            activationMode: action.activationMode,
                            onBindingChange: { newBinding in
                                action.hotkey = newBinding
                                settings.save()
                                notifyHotkeysChanged()
                            },
                            onModeChange: { newMode in
                                action.activationMode = newMode
                                settings.save()
                                notifyHotkeysChanged()
                            }
                        )
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func hotkeyRow(
        label: String,
        binding: HotkeyBinding,
        activationMode: ActivationMode,
        onBindingChange: @escaping (HotkeyBinding) -> Void,
        onModeChange: @escaping (ActivationMode) -> Void
    ) -> some View {
        HStack {
            Text(label)
                .frame(width: 100, alignment: .leading)
            HotkeyRecorderView(
                binding: Binding(
                    get: { binding },
                    set: { onBindingChange($0) }
                ),
                onConflict: { message in
                    conflictError = message
                    Task {
                        try? await Task.sleep(for: .seconds(3))
                        conflictError = nil
                    }
                }
            )
            Picker("", selection: Binding(
                get: { activationMode },
                set: { onModeChange($0) }
            )) {
                Text("Push-to-talk").tag(ActivationMode.pushToTalk)
                Text("Toggle").tag(ActivationMode.toggle)
            }
            .frame(width: 140)
        }
    }

    private func notifyHotkeysChanged() {
        NotificationCenter.default.post(
            name: NSNotification.Name("HotkeysChanged"),
            object: nil
        )
    }

    private func modeName(_ mode: String) -> String {
        switch mode {
        case "dictation": "Dictation"
        case "appleTranslate": "Apple Translate"
        case "quickAction": "Quick Action"
        case "quickClipboard": "Quick Clipboard"
        default: mode
        }
    }
}
