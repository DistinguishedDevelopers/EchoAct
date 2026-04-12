import Testing
import Foundation
@testable import EchoAct

@Suite("LLMProviderConfig")
struct LLMProviderConfigTests {
    @Test("JSON round-trip encoding")
    func jsonRoundTrip() throws {
        let config = LLMProviderConfig(
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            apiKey: "sk-test",
            model: "gpt-4o"
        )
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(LLMProviderConfig.self, from: data)
        #expect(decoded.name == "OpenAI")
        #expect(decoded.baseURL == "https://api.openai.com/v1")
    }
}
