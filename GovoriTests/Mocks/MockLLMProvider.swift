import Foundation
@testable import EchoAct

final class MockLLMProvider: LLMProvider, @unchecked Sendable {
    var responseToReturn = "processed text"
    var shouldFail = false

    func process(systemPrompt: String, userMessage: String) async throws -> String {
        if shouldFail { throw LLMError.requestFailed("Mock failure") }
        return responseToReturn
    }

    func testConnection() async throws -> Bool { !shouldFail }
}
