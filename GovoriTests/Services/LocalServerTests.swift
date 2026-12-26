import Testing
import Foundation
@testable import EchoAct

struct LocalServerHTTPTests {
    @Test("Request line and headers are parsed, query string ignored")
    func parseHead() throws {
        let raw = Data("POST /v1/audio/transcriptions?x=1 HTTP/1.1\r\nHost: mac.local\r\nContent-Length: 12\r\nAuthorization: Bearer abc\r\nExpect: 100-continue\r\n\r\nBODY".utf8)
        let parsed = try #require(LocalServerHTTP.parseHead(raw))
        #expect(parsed.head.method == "POST")
        #expect(parsed.head.path == "/v1/audio/transcriptions")
        #expect(parsed.head.contentLength == 12)
        #expect(parsed.head.headers["authorization"] == "Bearer abc")
        #expect(parsed.head.wantsContinue)
        #expect(String(decoding: raw[parsed.bodyStart...], as: UTF8.self) == "BODY")
    }

    @Test("An incomplete header block is not parsed yet")
    func incompleteHead() {
        #expect(LocalServerHTTP.parseHead(Data("POST / HTTP/1.1\r\nHost: x".utf8)) == nil)
    }

    @Test("Multipart boundary is read from the content type")
    func boundary() throws {
        let raw = Data("POST / HTTP/1.1\r\nContent-Type: multipart/form-data; boundary=\"XyZ\"\r\n\r\n".utf8)
        let head = try #require(LocalServerHTTP.parseHead(raw)).head
        #expect(head.multipartBoundary == "XyZ")
    }

    @Test("Multipart parts keep their name, filename and binary data")
    func multipart() {
        let binary = Data([0x00, 0x0D, 0x0A, 0xFF, 0x2D, 0x2D])
        var body = Data()
        body.append(Data("--B\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\ntext\r\n".utf8))
        body.append(Data("--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(binary)
        body.append(Data("\r\n--B--\r\n".utf8))
        let parts = LocalServerHTTP.parseMultipart(body: body, boundary: "B")
        #expect(parts.count == 2)
        #expect(parts[0].name == "response_format")
        #expect(String(decoding: parts[0].data, as: UTF8.self) == "text")
        #expect(parts[1].name == "file")
        #expect(parts[1].filename == "a.wav")
        #expect(parts[1].data == binary)
    }

    @Test("A body without the boundary gives no parts")
    func noParts() {
        #expect(LocalServerHTTP.parseMultipart(body: Data("hello".utf8), boundary: "B").isEmpty)
    }

    @Test("Token comparison")
    func tokenCompare() {
        #expect(LocalServerHTTP.constantTimeEquals("secret", "secret"))
        #expect(!LocalServerHTTP.constantTimeEquals("secret", "secreT"))
        #expect(!LocalServerHTTP.constantTimeEquals("secret", "secret2"))
        #expect(!LocalServerHTTP.constantTimeEquals("", "x"))
    }

    @Test("Responses carry status, length and body")
    func response() {
        let data = LocalServerHTTP.jsonResponse(status: 200, reason: "OK", object: ["text": "hi"])
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Length: 13"))
        #expect(text.hasSuffix("{\"text\":\"hi\"}"))
    }

    @MainActor
    @Test("Generated tokens are long and URL-safe")
    func token() {
        let token = LocalTranscriptionServer.generateToken()
        #expect(token.count >= 30)
        #expect(token.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(token != LocalTranscriptionServer.generateToken())
    }
}
