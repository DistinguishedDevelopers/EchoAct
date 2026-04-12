import Testing
import Foundation
import SwiftData
@testable import EchoAct

@Suite("HistoryService")
@MainActor
struct HistoryServiceTests {
    @Test("Save and retrieve entry")
    func saveAndRetrieve() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: TranscriptionEntry.self, configurations: config)
        let service = HistoryService(container: container)

        service.save(
            text: "hello world",
            processedText: nil,
            mode: .dictation,
            language: "en",
            duration: 2.5
        )

        let entries = service.fetchAll()
        #expect(entries.count == 1)
        #expect(entries[0].text == "hello world")
    }

    @Test("Search finds matching entries")
    func search() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: TranscriptionEntry.self, configurations: config)
        let service = HistoryService(container: container)

        service.save(text: "hello world", processedText: nil, mode: .dictation, language: "en", duration: 1)
        service.save(text: "goodbye world", processedText: nil, mode: .dictation, language: "en", duration: 1)

        let results = service.search(query: "hello")
        #expect(results.count == 1)
        #expect(results[0].text == "hello world")
    }
}
