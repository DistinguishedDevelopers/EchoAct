import SwiftUI
import AppKit

/// Settings for the optional local network transcription server.
struct LocalServerSettingsView: View {
    @Bindable var settings: SettingsService
    var server: LocalTranscriptionServer

    @State private var portText = ""
    @State private var showToken = false

    var body: some View {
        Form {
            Section("Local Server") {
                Toggle("Let other devices on my network transcribe with EchoAct", isOn: $settings.localServerEnabled)
                    .onChange(of: settings.localServerEnabled) { _, enabled in
                        if enabled, settings.localServerToken.isEmpty {
                            settings.localServerToken = LocalTranscriptionServer.generateToken()
                        }
                        notifyChanged()
                    }
                Text("Other devices send audio to this Mac and get the text back, using the speech engine selected in Audio. Off by default. Anyone with the token and network access can use it, so keep the token private.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if settings.localServerEnabled {
                Section("Connection") {
                    LabeledContent("Port") {
                        TextField("Port", text: $portText)
                            .labelsHidden()
                            .frame(width: 80)
                            .multilineTextAlignment(.trailing)
                            .onSubmit(applyPort)
                    }

                    LabeledContent("Access token") {
                        HStack(spacing: 8) {
                            Group {
                                if showToken {
                                    Text(settings.localServerToken).textSelection(.enabled)
                                } else {
                                    Text(String(repeating: "•", count: 16))
                                }
                            }
                            .font(.system(.body, design: .monospaced))
                            Button(showToken ? "Hide" : "Show") { showToken.toggle() }
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(settings.localServerToken, forType: .string)
                            }
                            Button("New token") {
                                settings.localServerToken = LocalTranscriptionServer.generateToken()
                                notifyChanged()
                            }
                        }
                    }

                    LabeledContent("Status") { statusView }
                }

                Section("How to use it") {
                    Text("Send the audio file with the Whisper-style request below, for example from a script, a shortcut or another app. WAV, M4A, MP3 and similar formats work.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(exampleCommand)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
                    Text("The reply is {\"text\": \"…\"}. Add -F response_format=text for plain text. A busy reply (503) means EchoAct is dictating; retry in a moment. Traffic is not encrypted, so use it on a network you trust.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { portText = String(settings.localServerPort) }
    }

    @ViewBuilder
    private var statusView: some View {
        switch server.status {
        case .listening(let port):
            Label("Listening on port \(port)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .stopped:
            Label("Not running", systemImage: "circle").foregroundStyle(.secondary)
        }
    }

    private var exampleCommand: String {
        let host = LocalTranscriptionServer.localAddresses().first ?? ProcessInfo.processInfo.hostName
        return "curl http://\(host):\(settings.localServerPort)/v1/audio/transcriptions \\\n  -H \"Authorization: Bearer \(showToken ? settings.localServerToken : "<token>")\" \\\n  -F file=@recording.wav"
    }

    private func applyPort() {
        if let port = Int(portText), (1024...65535).contains(port) {
            settings.localServerPort = port
            notifyChanged()
        } else {
            portText = String(settings.localServerPort)
        }
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: NSNotification.Name("LocalServerChanged"), object: nil)
    }
}
