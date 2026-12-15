import SwiftUI
import TinyASR

struct AboutView: View {
    var transcription: TranscriptionService

    var body: some View {
        Form {
            Section("EchoAct") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
                LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1")
            }
            Section("Speech Engine") {
                if let engine = transcription.activeEngine {
                    LabeledContent("Engine", value: engine.rawValue)
                } else {
                    LabeledContent("Engine", value: "Not configured")
                }

                switch transcription.activeEngine {
                case .fluidAudio:
                    LabeledContent("Model", value: "Parakeet TDT v3 (0.6B)")
                    LabeledContent("Backend", value: "CoreML / Neural Engine")
                case .appleSpeech:
                    LabeledContent("Backend", value: "Apple Speech Framework")
                case .tinyASR:
                    LabeledContent("Model", value: "TinyASR (\(TinyASRModel.selected.rawValue))")
                    LabeledContent("Backend", value: "CPU (Rust, INT4 Zipformer)")
                case .apiProvider:
                    LabeledContent("Backend", value: "Remote API (Whisper-compatible)")
                case nil:
                    EmptyView()
                }

                switch transcription.state {
                case .loading:
                    HStack {
                        Text("Loading...")
                        ProgressView()
                    }
                case .error(let msg):
                    HStack {
                        Text(msg).foregroundStyle(.red)
                        Button("Retry") {
                            Task { await transcription.loadModels() }
                        }
                    }
                default:
                    LabeledContent("Status", value: "Ready")
                }
            }
        }
        .formStyle(.grouped)
    }
}
