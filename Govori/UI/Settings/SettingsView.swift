import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case hotkeys = "Hotkeys"
    case audio = "Audio"
    case llmProviders = "Providers"
    case customActions = "Actions"
    case server = "Server"
    case about = "About"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gear"
        case .hotkeys: return "keyboard"
        case .audio: return "mic"
        case .llmProviders: return "brain"
        case .customActions: return "bolt"
        case .server: return "network"
        case .about: return "info.circle"
        }
    }
}

@MainActor
@Observable
final class SettingsNavigation {
    var selectedSection: SettingsSection = .general
}

struct SettingsView: View {
    @Bindable var settings: SettingsService
    var permissions: PermissionService
    var audio: AudioCaptureService
    var transcription: TranscriptionService
    var llm: LLMService
    var server: LocalTranscriptionServer
    var navigation: SettingsNavigation

    var body: some View {
        contentForSection(navigation.selectedSection)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    func contentForSection(_ section: SettingsSection) -> some View {
        switch section {
        case .general:
            GeneralSettingsView(settings: settings)
        case .hotkeys:
            HotkeySettingsView(settings: settings)
        case .audio:
            AudioSettingsView(audio: audio, transcription: transcription, settings: settings)
        case .llmProviders:
            LLMSettingsView(settings: settings)
        case .customActions:
            CustomActionsView(settings: settings, llm: llm)
        case .server:
            LocalServerSettingsView(settings: settings, server: server)
        case .about:
            AboutView(transcription: transcription)
        }
    }
}
