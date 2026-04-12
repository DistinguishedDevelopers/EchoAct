import SwiftUI

struct CustomActionsView: View {
    @Bindable var settings: SettingsService
    var llm: LLMService
    @State private var isAdding = false
    @State private var editingActionIndex: Int?
    @State private var testingPrompt: String?
    @State private var testingProviderName: String?

    var body: some View {
        Form {
            Section {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Actions process your voice input (or clipboard) through an LLM with a custom prompt. Each action can have its own hotkey, provider, and activation mode.")
                        Divider()
                        Text("**Placeholders** you can use in prompts:")
                            .padding(.top, 2)
                        Text("**{{transcription}}** — transcribed voice input")
                        Text("**{{userPrompt}}** — same as above, clearer when combined with clipboard")
                        Text("**{{clipboard}}** — current clipboard contents")
                        Text("**{{language}}** — detected language of the input")
                        Text("**{{targetLanguage}}** — translation target language")
                        Divider()
                        Text("If a prompt uses only {{clipboard}} (no {{transcription}} or {{userPrompt}}), the action fires instantly on hotkey press without recording.")
                            .foregroundStyle(.orange)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } label: {
                    Label("How Actions Work", systemImage: "info.circle")
                }
            }

            Section("Actions") {
                if settings.customActions.isEmpty {
                    Text("No actions yet. Add one or restore examples to get started.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(settings.customActions.enumerated()), id: \.element.id) { index, action in
                        actionRow(action: action, index: index)
                    }
                    .onDelete { indices in
                        settings.customActions.remove(atOffsets: indices)
                        settings.save()
                        notifyHotkeysChanged()
                    }
                    .onMove { source, destination in
                        settings.customActions.move(fromOffsets: source, toOffset: destination)
                        settings.save()
                    }
                }
                HStack {
                    Button("Add Action") { isAdding = true }
                    Spacer()
                    let missing = settings.missingExampleActions()
                    if !missing.isEmpty {
                        Menu("Restore Examples") {
                            Button("Add All (\(missing.count))") {
                                settings.addExampleActions(missing)
                            }
                            Divider()
                            ForEach(missing) { example in
                                Button(example.name) {
                                    settings.addExampleActions([example])
                                }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isAdding) {
            ActionEditSheet(
                providers: settings.providers,
                defaultProviderName: settings.effectiveProviderName(override: nil)
            ) { action in
                settings.customActions.append(action)
                settings.save()
                notifyHotkeysChanged()
                isAdding = false
            }
        }
        .sheet(item: $editingActionIndex) { index in
            ActionEditSheet(
                action: settings.customActions[index],
                providers: settings.providers,
                defaultProviderName: settings.effectiveProviderName(override: nil)
            ) { updated in
                settings.customActions[index] = updated
                settings.save()
                notifyHotkeysChanged()
                editingActionIndex = nil
            }
        }
        .sheet(item: $testingPrompt) { prompt in
            TestActionSheet(
                prompt: prompt,
                initialProviderName: testingProviderName,
                providers: settings.providers,
                targetLanguage: settings.translationTargetLanguage,
                llm: llm
            )
        }
    }

    @ViewBuilder
    private func actionRow(action: CustomAction, index: Int) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(action.name).font(.headline)
                    if !action.needsRecording {
                        Image(systemName: "doc.on.clipboard")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                let providerLabel = settings.effectiveProviderName(override: action.providerOverride) ?? "No provider"
                Text("\(providerLabel) · \(action.promptTemplate.prefix(60))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Test") {
                testingPrompt = action.promptTemplate
                testingProviderName = settings.effectiveProviderName(override: action.providerOverride)
            }
            .font(.caption)
        }
        .contentShape(Rectangle())
        .onTapGesture { editingActionIndex = index }
    }

    private func notifyHotkeysChanged() {
        NotificationCenter.default.post(
            name: NSNotification.Name("HotkeysChanged"),
            object: nil
        )
    }
}

extension Int: @retroactive Identifiable {
    public var id: Int { self }
}

extension String: @retroactive Identifiable {
    public var id: String { self }
}

// MARK: - Action Edit Sheet

struct ActionEditSheet: View {
    @State private var name: String
    @State private var promptTemplate: String
    @State private var activationMode: ActivationMode
    @State private var hotkey: HotkeyBinding
    @State private var providerName: String?
    @State private var excludeFromHistory: Bool
    @State private var hotkeyConflict: String?
    private let existingID: UUID?
    let providers: [LLMProviderConfig]
    let onSave: (CustomAction) -> Void
    @Environment(\.dismiss) var dismiss

    private static let placeholders: [(tag: String, label: String)] = [
        ("{{transcription}}", "transcribed voice"),
        ("{{userPrompt}}", "voice as instruction"),
        ("{{clipboard}}", "clipboard contents"),
        ("{{language}}", "detected language"),
        ("{{targetLanguage}}", "target language"),
    ]

    init(action: CustomAction? = nil, providers: [LLMProviderConfig], defaultProviderName: String?, onSave: @escaping (CustomAction) -> Void) {
        _name = State(initialValue: action?.name ?? "")
        _promptTemplate = State(initialValue: action?.promptTemplate ?? "")
        _activationMode = State(initialValue: action?.activationMode ?? .pushToTalk)
        _hotkey = State(initialValue: action?.hotkey ?? HotkeyBinding(keyCode: 0, modifiers: KeyModifiers(rawValue: 0)))
        // For new actions, pre-select the effective default provider
        _providerName = State(initialValue: action?.providerOverride ?? defaultProviderName)
        _excludeFromHistory = State(initialValue: action?.excludeFromHistory ?? false)
        existingID = action?.id
        self.providers = providers
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 16) {
            Form {
                TextField("Name:", text: $name)
                LabeledContent("Hotkey:") {
                    HStack {
                        HotkeyRecorderView(
                            binding: $hotkey,
                            onConflict: { message in
                                hotkeyConflict = message
                                Task {
                                    try? await Task.sleep(for: .seconds(3))
                                    hotkeyConflict = nil
                                }
                            }
                        )
                        Picker("", selection: $activationMode) {
                            Text("Push-to-talk").tag(ActivationMode.pushToTalk)
                            Text("Toggle").tag(ActivationMode.toggle)
                        }
                        .frame(width: 140)
                    }
                }
                if let hotkeyConflict {
                    Text(hotkeyConflict)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if !providers.isEmpty {
                    Picker("Provider:", selection: $providerName) {
                        ForEach(providers) { provider in
                            Text("\(provider.name) (\(Int(provider.timeout))s)").tag(Optional(provider.name))
                        }
                    }
                }
                Toggle("Exclude from history", isOn: $excludeFromHistory)
            }
            .formStyle(.grouped)

            VStack(alignment: .leading, spacing: 4) {
                Text("Prompt template:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $promptTemplate)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                placeholderChips
            }
            .padding(.horizontal)

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    let action = CustomAction(
                        id: existingID ?? UUID(),
                        name: name,
                        hotkey: hotkey,
                        activationMode: activationMode,
                        promptTemplate: promptTemplate,
                        providerOverride: providerName,
                        excludeFromHistory: excludeFromHistory
                    )
                    onSave(action)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty || promptTemplate.isEmpty)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .frame(width: 480, height: 480)
    }

    private var placeholderChips: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Click to insert:")
                .font(.caption)
                .foregroundStyle(.secondary)
            FlowLayout(spacing: 6) {
                ForEach(Self.placeholders, id: \.tag) { placeholder in
                    Button {
                        promptTemplate.append(placeholder.tag)
                    } label: {
                        HStack(spacing: 4) {
                            Text(placeholder.tag)
                                .font(.system(.caption, design: .monospaced))
                                .fontWeight(.medium)
                            Text("— \(placeholder.label)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.accentColor.opacity(0.3), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            if promptTemplate.contains("{{clipboard}}") && !promptTemplate.contains("{{transcription}}") && !promptTemplate.contains("{{userPrompt}}") {
                Label("This action will fire instantly without voice recording.", systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// Simple flow layout that wraps items to the next line when they don't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y), proposal: .unspecified)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (positions: [CGPoint], size: CGSize) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
        }

        return (positions, CGSize(width: maxX, height: y + rowHeight))
    }
}

// MARK: - Test Action Sheet

struct TestActionSheet: View {
    let prompt: String
    let initialProviderName: String?
    let providers: [LLMProviderConfig]
    let targetLanguage: String
    let llm: LLMService

    @State private var testText = ""
    @State private var selectedProviderID: UUID?
    @State private var result = ""
    @State private var isLoading = false
    @State private var error: String?
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Form {
                if providers.isEmpty {
                    LabeledContent("Provider:") {
                        Label("No providers configured", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                    }
                } else {
                    Picker("Provider:", selection: $selectedProviderID) {
                        ForEach(providers) { provider in
                            Text("\(provider.name) (\(Int(provider.timeout))s)").tag(Optional(provider.id))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: 70)

            VStack(alignment: .leading, spacing: 4) {
                Text("Input text (replaces {{transcription}}):")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $testText)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                    .frame(height: 80)
            }
            .padding(.horizontal)

            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
            }

            if !result.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Result:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ScrollView {
                        Text(result)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                    .frame(height: 100)
                }
                .padding(.horizontal)
            }

            Spacer()

            HStack {
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Send") { runTest() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(testText.isEmpty || selectedProvider == nil || isLoading)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .frame(width: 500, height: 420)
        .onAppear {
            if let name = initialProviderName,
               let provider = providers.first(where: { $0.name == name }) {
                selectedProviderID = provider.id
            } else {
                selectedProviderID = providers.first?.id
            }
        }
    }

    private var selectedProvider: LLMProviderConfig? {
        providers.first { $0.id == selectedProviderID }
    }

    private func runTest() {
        guard let config = selectedProvider else { return }
        isLoading = true
        error = nil
        result = ""

        Task {
            do {
                let response = try await llm.testAction(
                    prompt: prompt,
                    testText: testText,
                    providerConfig: config,
                    targetLanguage: targetLanguage
                )
                result = response
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }
}
