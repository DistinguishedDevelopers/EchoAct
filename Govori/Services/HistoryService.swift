import Foundation
import SwiftData

@MainActor
@Observable
final class HistoryService {
    private let container: ModelContainer
    private var context: ModelContext
    private(set) var changeCount = 0

    init(container: ModelContainer? = nil) {
        if let container {
            self.container = container
        } else {
            self.container = try! ModelContainer(for: TranscriptionEntry.self)
        }
        self.context = ModelContext(self.container)
    }

    func save(
        text: String,
        processedText: String?,
        mode: TranscriptionMode,
        customActionName: String? = nil,
        actionDisplayName: String? = nil,
        language: String?,
        duration: TimeInterval
    ) {
        let entry = TranscriptionEntry(
            text: text,
            processedText: processedText,
            mode: mode,
            customActionName: customActionName,
            actionDisplayName: actionDisplayName,
            language: language,
            duration: duration
        )
        context.insert(entry)
        try? context.save()
        changeCount += 1
    }

    func fetchAll(limit: Int? = nil) -> [TranscriptionEntry] {
        var descriptor = FetchDescriptor<TranscriptionEntry>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        if let limit { descriptor.fetchLimit = limit }
        return (try? context.fetch(descriptor)) ?? []
    }

    func search(query: String) -> [TranscriptionEntry] {
        let predicate = #Predicate<TranscriptionEntry> {
            $0.text.localizedStandardContains(query) ||
            ($0.processedText?.localizedStandardContains(query) ?? false)
        }
        let descriptor = FetchDescriptor<TranscriptionEntry>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func fetchFiltered(mode: TranscriptionMode? = nil, language: String? = nil, from: Date? = nil, to: Date? = nil) -> [TranscriptionEntry] {
        let modeRaw = mode?.rawValue
        let predicate = #Predicate<TranscriptionEntry> { entry in
            (modeRaw == nil || entry.mode == modeRaw!) &&
            (language == nil || entry.language == language!) &&
            (from == nil || entry.timestamp >= from!) &&
            (to == nil || entry.timestamp <= to!)
        }
        let descriptor = FetchDescriptor<TranscriptionEntry>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func delete(_ entry: TranscriptionEntry) {
        context.delete(entry)
        try? context.save()
        changeCount += 1
    }

    func deleteAll() {
        let entries = fetchAll()
        for entry in entries {
            context.delete(entry)
        }
        try? context.save()
        changeCount += 1
    }

    func exportJSON(entries: [TranscriptionEntry]) -> Data? {
        let items = entries.map { [
            "text": $0.text,
            "processedText": $0.processedText ?? "",
            "mode": $0.mode,
            "action": $0.resolvedActionName,
            "language": $0.language ?? "",
            "duration": String($0.duration),
            "timestamp": ISO8601DateFormatter().string(from: $0.timestamp),
        ] }
        return try? JSONSerialization.data(withJSONObject: items, options: .prettyPrinted)
    }

    func exportCSV(entries: [TranscriptionEntry]) -> String {
        var csv = "timestamp,action,mode,language,duration,text,processedText\n"
        let formatter = ISO8601DateFormatter()
        for e in entries {
            let action = e.resolvedActionName.replacingOccurrences(of: "\"", with: "\"\"")
            let text = e.text.replacingOccurrences(of: "\"", with: "\"\"")
            let processed = (e.processedText ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            csv += "\"\(formatter.string(from: e.timestamp))\",\"\(action)\",\"\(e.mode)\",\"\(e.language ?? "")\",\(e.duration),\"\(text)\",\"\(processed)\"\n"
        }
        return csv
    }
}
