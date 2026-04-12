import Foundation

protocol LLMProvider: Sendable {
    func process(systemPrompt: String, userMessage: String) async throws -> String
    func testConnection() async throws -> Bool
}

enum LLMError: Error, LocalizedError {
    case requestFailed(String)
    case invalidResponse
    case timeout

    var errorDescription: String? {
        switch self {
        case .requestFailed(let msg): "LLM request failed: \(msg)"
        case .invalidResponse: "Invalid response from LLM provider."
        case .timeout: "LLM request timed out."
        }
    }
}
