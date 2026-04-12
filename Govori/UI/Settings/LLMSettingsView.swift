import SwiftUI

struct LLMSettingsView: View {
    @Bindable var settings: SettingsService
    @State private var editingProvider: LLMProviderConfig?
    @State private var isAdding = false

    var body: some View {
        Form {
            Section("Providers") {
                ForEach(settings.providers) { provider in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(provider.name).font(.headline)
                                if settings.defaultProviderName == provider.name {
                                    Text("Default")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.green.opacity(0.2))
                                        .foregroundStyle(.green)
                                        .clipShape(Capsule())
                                }
                            }
                            Text("\(provider.model) · \(Int(provider.timeout))s timeout")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Clone") {
                            let clone = LLMProviderConfig(
                                name: "\(provider.name) Copy",
                                baseURL: provider.baseURL,
                                apiKey: provider.apiKey,
                                model: provider.model,
                                timeout: provider.timeout
                            )
                            settings.providers.append(clone)
                            settings.save()
                            NotificationCenter.default.post(name: NSNotification.Name("LLMProviderChanged"), object: nil)
                            editingProvider = clone
                        }
                        if settings.defaultProviderName != provider.name {
                            Button("Make Default") {
                                settings.defaultProviderName = provider.name
                                settings.save()
                                NotificationCenter.default.post(name: NSNotification.Name("LLMProviderChanged"), object: nil)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editingProvider = provider }
                }
                .onDelete { indices in
                    let removedNames = indices.map { settings.providers[$0].name }
                    settings.providers.remove(atOffsets: indices)
                    // If we removed the default, pick a new one
                    if let defaultName = settings.defaultProviderName, removedNames.contains(defaultName) {
                        settings.defaultProviderName = settings.providers.first?.name
                    }
                    settings.save()
                    NotificationCenter.default.post(name: NSNotification.Name("LLMProviderChanged"), object: nil)
                }
                Button("Add Provider") { isAdding = true }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isAdding) {
            ProviderEditSheet(provider: LLMProviderConfig(name: "", baseURL: "https://api.openai.com/v1", apiKey: "", model: "gpt-4o")) { newProvider in
                let isFirst = settings.providers.isEmpty
                settings.providers.append(newProvider)
                if isFirst || settings.defaultProviderName == nil {
                    settings.defaultProviderName = newProvider.name
                }
                settings.save()
                NotificationCenter.default.post(name: NSNotification.Name("LLMProviderChanged"), object: nil)
                isAdding = false
            }
        }
        .sheet(item: $editingProvider) { provider in
            ProviderEditSheet(provider: provider) { updated in
                if let idx = settings.providers.firstIndex(where: { $0.id == updated.id }) {
                    // If this was the default and name changed, update the default name
                    if settings.defaultProviderName == settings.providers[idx].name {
                        settings.defaultProviderName = updated.name
                    }
                    settings.providers[idx] = updated
                    settings.save()
                    NotificationCenter.default.post(name: NSNotification.Name("LLMProviderChanged"), object: nil)
                }
                editingProvider = nil
            }
        }
    }
}

private enum ProviderPreset: String, CaseIterable, Identifiable {
    case custom = "Custom"
    case openAI = "OpenAI"
    case openRouter = "OpenRouter"
    case groq = "Groq"
    case together = "Together AI"
    case deepSeek = "DeepSeek"
    case assemblyAI = "AssemblyAI"
    case assemblyAIGateway = "AssemblyAI LLM Gateway"

    var id: String { rawValue }

    var baseURL: String {
        switch self {
        case .custom: return ""
        case .openAI: return "https://api.openai.com/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .together: return "https://api.together.xyz/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .assemblyAI: return "https://api.assemblyai.com"
        case .assemblyAIGateway: return "https://llm-gateway.assemblyai.com/v1"
        }
    }

    var suggestedModel: String {
        switch self {
        case .custom: return ""
        case .openAI: return "gpt-4o"
        case .openRouter: return "openai/gpt-4o"
        case .groq: return "llama-3.3-70b-versatile"
        case .together: return "meta-llama/Llama-3.3-70B-Instruct-Turbo"
        case .deepSeek: return "deepseek-chat"
        case .assemblyAI: return "universal-3-pro"
        case .assemblyAIGateway: return "anthropic/claude-sonnet-4"
        }
    }
}

struct ProviderEditSheet: View {
    @State var provider: LLMProviderConfig
    @State private var showModelBrowser = false
    @State private var showAPIKey = false
    @State private var testState: TestState = .idle
    let onSave: (LLMProviderConfig) -> Void
    @Environment(\.dismiss) var dismiss

    private enum TestState: Equatable {
        case idle
        case testing
        case success(Int)
        case failure(String)
    }

    var body: some View {
        Form {
            TextField("Name", text: $provider.name)

            LabeledContent("Base URL") {
                HStack(spacing: 4) {
                    TextField("", text: $provider.baseURL)
                    Menu {
                        ForEach(ProviderPreset.allCases.filter { $0 != .custom }) { preset in
                            Button(preset.rawValue) {
                                provider.baseURL = preset.baseURL
                                if provider.name.isEmpty || ProviderPreset.allCases.contains(where: { $0.rawValue == provider.name }) {
                                    provider.name = preset.rawValue
                                }
                                if provider.model.isEmpty || ProviderPreset.allCases.contains(where: { $0.suggestedModel == provider.model }) {
                                    provider.model = preset.suggestedModel
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down.circle")
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }

            LabeledContent("API Key") {
                HStack(spacing: 4) {
                    if showAPIKey {
                        TextField("", text: $provider.apiKey)
                    } else {
                        SecureField("", text: $provider.apiKey)
                    }
                    Button {
                        showAPIKey.toggle()
                    } label: {
                        Image(systemName: showAPIKey ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(showAPIKey ? "Hide API key" : "Show API key")

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(provider.apiKey, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(provider.apiKey.isEmpty)
                    .help("Copy API key")
                }
            }

            LabeledContent("Model") {
                HStack(spacing: 4) {
                    TextField("", text: $provider.model)
                    Button {
                        showModelBrowser = true
                    } label: {
                        Image(systemName: "list.bullet.rectangle")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(provider.baseURL.isEmpty || provider.apiKey.isEmpty)
                    .help("Browse available models")
                }
            }

            Picker("Timeout", selection: $provider.timeout) {
                Text("15 seconds").tag(15.0)
                Text("30 seconds").tag(30.0)
                Text("60 seconds").tag(60.0)
                Text("120 seconds").tag(120.0)
            }

            Section {
                HStack(spacing: 8) {
                    Button("Test Connection") { Task { await testConnection() } }
                        .disabled(provider.baseURL.isEmpty || provider.apiKey.isEmpty || testState == .testing)

                    switch testState {
                    case .idle:
                        EmptyView()
                    case .testing:
                        ProgressView()
                            .controlSize(.small)
                        Text("Testing...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .success(let count):
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(isAssemblyAIProvider ? "Connected — API key valid" : "Connected — \(count) models available")
                            .font(.caption)
                            .foregroundStyle(.green)
                    case .failure(let message):
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.red)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 450)
        .sheet(isPresented: $showModelBrowser) {
            ModelBrowserSheet(baseURL: provider.baseURL, apiKey: provider.apiKey) { modelID in
                provider.model = modelID
                showModelBrowser = false
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { onSave(provider) }
                    .disabled(provider.name.isEmpty || provider.baseURL.isEmpty || provider.apiKey.isEmpty || provider.model.isEmpty)
            }
        }
    }

    private var isAssemblyAIProvider: Bool {
        provider.baseURL.contains("assemblyai.com") && !provider.baseURL.contains("llm-gateway")
    }

    private func testConnection() async {
        testState = .testing

        if isAssemblyAIProvider {
            await testAssemblyAIConnection()
        } else {
            await testOpenAICompatibleConnection()
        }
    }

    /// Test AssemblyAI by hitting GET /v2/transcript with a limit of 1
    private func testAssemblyAIConnection() async {
        let urlString = provider.baseURL.hasSuffix("/")
            ? "\(provider.baseURL)v2/transcript?limit=1"
            : "\(provider.baseURL)/v2/transcript?limit=1"

        guard let url = URL(string: urlString) else {
            testState = .failure("Invalid base URL")
            return
        }

        var request = URLRequest(url: url)
        request.setValue(provider.apiKey, forHTTPHeaderField: "authorization")
        request.timeoutInterval = 10

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let http = response as? HTTPURLResponse else {
                testState = .failure("Invalid response")
                return
            }

            switch http.statusCode {
            case 200:
                testState = .success(2) // AssemblyAI has 2 speech models
            case 401:
                testState = .failure("Authentication failed — check your API key")
            case 403:
                testState = .failure("Access denied — API key lacks permissions")
            default:
                let errorBody = String(data: data, encoding: .utf8) ?? ""
                testState = .failure("HTTP \(http.statusCode): \(errorBody)")
            }
        } catch let error as URLError where error.code == .timedOut {
            testState = .failure("Connection timed out")
        } catch let error as URLError where error.code == .cannotConnectToHost {
            testState = .failure("Cannot connect — check your base URL")
        } catch {
            testState = .failure(error.localizedDescription)
        }
    }

    /// Test OpenAI-compatible providers by hitting /models
    private func testOpenAICompatibleConnection() async {
        let urlString = provider.baseURL.hasSuffix("/")
            ? "\(provider.baseURL)models"
            : "\(provider.baseURL)/models"

        guard let url = URL(string: urlString) else {
            testState = .failure("Invalid base URL")
            return
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(provider.apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let http = response as? HTTPURLResponse else {
                testState = .failure("Invalid response")
                return
            }

            switch http.statusCode {
            case 200:
                struct ModelsResponse: Decodable {
                    struct Model: Decodable { let id: String }
                    let data: [Model]
                }
                if let decoded = try? JSONDecoder().decode(ModelsResponse.self, from: data) {
                    testState = .success(decoded.data.count)
                } else {
                    testState = .success(0)
                }
            case 401:
                testState = .failure("Authentication failed — check your API key")
            case 403:
                testState = .failure("Access denied — API key lacks permissions")
            case 404:
                testState = .failure("Endpoint not found — check your base URL")
            default:
                testState = .failure("HTTP \(http.statusCode)")
            }
        } catch let error as URLError where error.code == .timedOut {
            testState = .failure("Connection timed out")
        } catch let error as URLError where error.code == .cannotConnectToHost {
            testState = .failure("Cannot connect — check your base URL")
        } catch {
            testState = .failure(error.localizedDescription)
        }
    }
}

// MARK: - Model Browser

struct ModelBrowserSheet: View {
    let baseURL: String
    let apiKey: String
    let onSelect: (String) -> Void

    @State private var models: [String] = []
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var error: String?
    @Environment(\.dismiss) var dismiss

    private var filteredModels: [String] {
        if searchText.isEmpty { return models }
        return models.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Select Model")
                    .font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }
            }
            .padding()

            TextField("Search models...", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)
                .padding(.bottom, 8)

            if isLoading {
                Spacer()
                ProgressView("Fetching models...")
                Spacer()
            } else if let error {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                    Button("Retry") { Task { await fetchModels() } }
                }
                .padding()
                Spacer()
            } else if filteredModels.isEmpty {
                Spacer()
                Text(models.isEmpty ? "No models found" : "No matching models")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(filteredModels, id: \.self) { model in
                    Button {
                        onSelect(model)
                    } label: {
                        Text(model)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 400, height: 400)
        .task { await fetchModels() }
    }

    private func fetchModels() async {
        isLoading = true
        error = nil

        let urlString = baseURL.hasSuffix("/")
            ? "\(baseURL)models"
            : "\(baseURL)/models"

        guard let url = URL(string: urlString) else {
            error = "Invalid base URL"
            isLoading = false
            return
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                error = "Invalid response"
                isLoading = false
                return
            }

            guard httpResponse.statusCode == 200 else {
                error = "HTTP \(httpResponse.statusCode) — check your API key and base URL"
                isLoading = false
                return
            }

            struct ModelsResponse: Decodable {
                struct Model: Decodable {
                    let id: String
                }
                let data: [Model]
            }

            let decoded = try JSONDecoder().decode(ModelsResponse.self, from: data)
            models = decoded.data.map(\.id).sorted()
        } catch is DecodingError {
            error = "Unexpected response format"
        } catch {
            self.error = error.localizedDescription
        }

        isLoading = false
    }
}
