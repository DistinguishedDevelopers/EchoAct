import SwiftUI

struct HistoryView: View {
    var history: HistoryService
    var textInsertion: TextInsertionService
    var settings: SettingsService
    var accessibilityGranted: Bool

    @State private var searchText = ""
    @State private var modeFilter: TranscriptionMode?
    @State private var entries: [TranscriptionEntry] = []
    @State private var showClearConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Search transcriptions...", text: $searchText)
                    .textFieldStyle(.plain)
                Picker("Action", selection: $modeFilter) {
                    Text("All").tag(nil as TranscriptionMode?)
                    Text("Dictation").tag(TranscriptionMode.dictation as TranscriptionMode?)
                    Text("Translate").tag(TranscriptionMode.translate as TranscriptionMode?)
                    Text("Smart Fix").tag(TranscriptionMode.smartFix as TranscriptionMode?)
                    Text("Custom").tag(TranscriptionMode.custom as TranscriptionMode?)
                }
                .frame(width: 120)
                Menu("Export") {
                    Button("JSON") { exportJSON() }
                    Button("CSV") { exportCSV() }
                    Button("Plain Text") { exportText() }
                }
                Button(role: .destructive) {
                    showClearConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .help("Clear all history")
                .disabled(entries.isEmpty)
            }
            .padding()

            Divider()

            List {
                ForEach(entries, id: \.id) { entry in
                    HistoryEntryRow(entry: entry)
                        .contextMenu {
                            Button("Copy") { copyEntry(entry) }
                            Button("Re-insert") { reInsert(entry) }
                            Divider()
                            Button("Delete", role: .destructive) {
                                history.delete(entry)
                                refresh()
                            }
                        }
                }
                .onDelete { indices in
                    for index in indices {
                        history.delete(entries[index])
                    }
                    refresh()
                }
            }
        }
        .frame(minWidth: 500, minHeight: 400)
        .onAppear { refresh() }
        .onChange(of: searchText) { _, _ in refresh() }
        .onChange(of: modeFilter) { _, _ in refresh() }
        .onChange(of: history.changeCount) { _, _ in refresh() }
        .alert("Clear History", isPresented: $showClearConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Clear All", role: .destructive) {
                history.deleteAll()
                refresh()
            }
        } message: {
            Text("Are you sure you want to delete all history entries? This cannot be undone.")
        }
    }

    private func refresh() {
        if searchText.isEmpty {
            entries = history.fetchFiltered(mode: modeFilter)
        } else {
            entries = history.search(query: searchText)
        }
    }

    private func copyEntry(_ entry: TranscriptionEntry) {
        let text = entry.processedText ?? entry.text
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func reInsert(_ entry: TranscriptionEntry) {
        let text = entry.processedText ?? entry.text
        textInsertion.insert(text: text, autoInsert: true, preserveClipboard: settings.preserveClipboard)
    }

    private func exportJSON() {
        guard let data = history.exportJSON(entries: entries) else { return }
        saveToFile(data: data, extension: "json")
    }

    private func exportCSV() {
        let csv = history.exportCSV(entries: entries)
        guard let data = csv.data(using: .utf8) else { return }
        saveToFile(data: data, extension: "csv")
    }

    private func exportText() {
        let text = entries.map { $0.processedText ?? $0.text }.joined(separator: "\n\n---\n\n")
        guard let data = text.data(using: .utf8) else { return }
        saveToFile(data: data, extension: "txt")
    }

    private func saveToFile(data: Data, extension ext: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.data]
        panel.nameFieldStringValue = "govori-export.\(ext)"
        panel.begin { response in
            if response == .OK, let url = panel.url {
                try? data.write(to: url)
            }
        }
    }
}

struct HistoryEntryRow: View {
    let entry: TranscriptionEntry

    private var hasOutput: Bool {
        entry.processedText != nil && !entry.processedText!.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.resolvedActionName)
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(modeColor.opacity(0.2))
                    .foregroundStyle(modeColor)
                    .cornerRadius(4)
                if let lang = entry.language {
                    Text(lang)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(String(format: "%.1fs", entry.duration))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                Text(entry.timestamp, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if hasOutput {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Input:")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(entry.text)
                        .lineLimit(2)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    Text("Output:")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(entry.processedText!)
                        .lineLimit(3)
                        .font(.system(size: 13))
                }
            } else {
                Text(entry.text)
                    .lineLimit(3)
                    .font(.system(size: 13))
            }
        }
        .padding(.vertical, 4)
    }

    private var modeColor: Color {
        switch TranscriptionMode(rawValue: entry.mode) {
        case .dictation: .blue
        case .translate: .green
        case .smartFix: .orange
        case .custom: .purple
        case .none: .gray
        }
    }
}
