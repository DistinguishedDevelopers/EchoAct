import Foundation

struct LLMProviderConfig: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var baseURL: String
    // TODO: store apiKey in Keychain; do not persist to config.json in production
    var apiKey: String
    var model: String
    var timeout: TimeInterval = 30
}
