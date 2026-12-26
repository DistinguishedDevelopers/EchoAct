import Foundation
import Network

/// Optional HTTP server that lets other devices on the local network use this Mac's speech engine.
///
/// `POST /v1/audio/transcriptions` accepts a multipart upload (OpenAI/Whisper style: `file`, optional
/// `response_format` of `json` or `text`) or a raw audio body, and answers with the transcription.
/// Every request except `GET /health` needs `Authorization: Bearer <token>`.
@MainActor
@Observable
final class LocalTranscriptionServer {
    enum Status: Equatable {
        case stopped
        case listening(UInt16)
        case failed(String)
    }

    /// Uploads above this size are refused (about an hour of 16 kHz mono WAV).
    static let maxBodyBytes = 200 * 1024 * 1024

    private(set) var status: Status = .stopped

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connections: [ObjectIdentifier: LocalServerConnection] = [:]
    @ObservationIgnored private let transcribe: @MainActor (URL) async throws -> String

    init(transcribe: @escaping @MainActor (URL) async throws -> String) {
        self.transcribe = transcribe
    }

    func start(port: UInt16, token: String) {
        stop()
        guard !token.isEmpty else {
            status = .failed("Set an access token first.")
            return
        }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            status = .failed("Invalid port.")
            return
        }
        do {
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.listenerStateChanged(state, port: port, listener: listener) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection, token: token) }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections.values { connection.close() }
        connections.removeAll()
        if case .failed = status { return }
        status = .stopped
    }

    private func listenerStateChanged(_ state: NWListener.State, port: UInt16, listener: NWListener) {
        guard listener === self.listener else { return }
        switch state {
        case .ready:
            status = .listening(port)
            print("Local server listening on port \(port)")
        case .failed(let error):
            print("Local server failed: \(error)")
            listener.cancel()
            self.listener = nil
            if case .posix(let code) = error, code == .EADDRINUSE {
                status = .failed("Port \(port) is already used by another app. Choose a different port.")
            } else {
                status = .failed(error.localizedDescription)
            }
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection, token: String) {
        let handler = LocalServerConnection(connection: connection, token: token, transcribe: transcribe) { [weak self] closed in
            self?.connections.removeValue(forKey: ObjectIdentifier(closed))
        }
        connections[ObjectIdentifier(handler)] = handler
        handler.start()
    }

    /// IPv4 addresses of this Mac's network interfaces (Wi-Fi, Ethernet), for showing the URL to use.
    static func localAddresses() -> [String] {
        var result: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }
        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(interface.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = interface.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                result.append(String(cString: host))
            }
        }
        return result
    }

    /// A random URL-safe access token.
    static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// One client connection: reads a single request, answers it and closes.
@MainActor
private final class LocalServerConnection {
    private let connection: NWConnection
    private let token: String
    private let transcribe: @MainActor (URL) async throws -> String
    private let onClose: @MainActor (LocalServerConnection) -> Void

    private var buffer = Data()
    private var head: HTTPRequestHead?
    private var bodyStart = 0
    private var sentContinue = false
    private var finished = false
    private var timeoutTask: Task<Void, Never>?

    init(connection: NWConnection, token: String, transcribe: @escaping @MainActor (URL) async throws -> String,
         onClose: @escaping @MainActor (LocalServerConnection) -> Void) {
        self.connection = connection
        self.token = token
        self.transcribe = transcribe
        self.onClose = onClose
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { Task { @MainActor in self?.close() } }
        }
        connection.start(queue: .main)
        // A client that stalls for too long is dropped.
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            self?.close()
        }
        receive()
    }

    func close() {
        guard !finished else { return }
        finished = true
        timeoutTask?.cancel()
        connection.cancel()
        onClose(self)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, !self.finished else { return }
                if let data { self.buffer.append(data) }
                if error != nil { self.close(); return }
                self.process(connectionEnded: isComplete)
            }
        }
    }

    private func process(connectionEnded: Bool) {
        if head == nil {
            guard let parsed = LocalServerHTTP.parseHead(buffer) else {
                if connectionEnded || buffer.count > 64 * 1024 { close() } else { receive() }
                return
            }
            head = parsed.head
            bodyStart = parsed.bodyStart
            guard validate(parsed.head) else { return }
            if parsed.head.wantsContinue, !sentContinue {
                sentContinue = true
                connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            }
        }
        guard let head else { return }
        let available = buffer.count - bodyStart
        if available >= head.contentLength {
            let body = buffer.subdata(in: bodyStart..<(bodyStart + head.contentLength))
            buffer = Data()
            handle(head, body: body)
        } else if connectionEnded {
            close()
        } else {
            receive()
        }
    }

    /// Checks route, method, size and token before any body is read. Sends the error and returns false when refused.
    private func validate(_ head: HTTPRequestHead) -> Bool {
        if head.path == "/health" {
            guard head.method == "GET" else { send(error: "Method not allowed", status: 405, reason: "Method Not Allowed"); return false }
            return true
        }
        guard head.path == "/v1/audio/transcriptions" else {
            send(error: "Not found. Use POST /v1/audio/transcriptions.", status: 404, reason: "Not Found")
            return false
        }
        let provided = head.headers["authorization"].flatMap { value -> String? in
            guard value.lowercased().hasPrefix("bearer ") else { return nil }
            return String(value.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespaces)
        } ?? ""
        guard LocalServerHTTP.constantTimeEquals(provided, token) else {
            send(error: "Invalid or missing access token.", status: 401, reason: "Unauthorized", extra: ["WWW-Authenticate": "Bearer"])
            return false
        }
        guard head.method == "POST" else {
            send(error: "Method not allowed", status: 405, reason: "Method Not Allowed")
            return false
        }
        guard head.contentLength > 0 else {
            send(error: "Empty request body.", status: 400, reason: "Bad Request")
            return false
        }
        guard head.contentLength <= LocalTranscriptionServer.maxBodyBytes else {
            send(error: "Upload is too large.", status: 413, reason: "Payload Too Large")
            return false
        }
        return true
    }

    private func handle(_ head: HTTPRequestHead, body: Data) {
        if head.path == "/health" {
            sendJSON(["status": "ok"])
            return
        }

        var audio: Data?
        var filename: String?
        var responseFormat = "json"
        if let boundary = head.multipartBoundary {
            let parts = LocalServerHTTP.parseMultipart(body: body, boundary: boundary)
            if let file = parts.first(where: { $0.name == "file" }) ?? parts.first(where: { $0.filename != nil }) {
                audio = file.data
                filename = file.filename
            }
            if let format = parts.first(where: { $0.name == "response_format" }) {
                responseFormat = String(decoding: format.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else if let type = head.headers["content-type"]?.lowercased(), type.hasPrefix("audio/") || type.hasPrefix("application/octet-stream") {
            audio = body // raw audio in the request body
        }
        guard let audio, !audio.isEmpty else {
            send(error: "Send an audio file as multipart field \"file\" or as a raw audio body.", status: 400, reason: "Bad Request")
            return
        }

        let ext = Self.safeExtension(from: filename)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("echoact-upload-\(UUID().uuidString).\(ext)")
        do {
            try audio.write(to: url, options: .atomic)
        } catch {
            send(error: "Could not store the upload.", status: 500, reason: "Internal Server Error")
            return
        }

        Task { [weak self] in
            defer { try? FileManager.default.removeItem(at: url) }
            guard let self else { return }
            do {
                let text = try await self.transcribe(url)
                if responseFormat == "text" {
                    self.send(LocalServerHTTP.response(status: 200, reason: "OK", contentType: "text/plain; charset=utf-8", body: Data(text.utf8)))
                } else {
                    self.sendJSON(["text": text])
                }
            } catch TranscriptionService.RemoteTranscriptionError.busy {
                self.send(error: "EchoAct is busy (dictating or processing). Try again in a moment.", status: 503, reason: "Service Unavailable", extra: ["Retry-After": "2"])
            } catch {
                self.send(error: error.localizedDescription, status: 500, reason: "Internal Server Error")
            }
        }
    }

    /// Keeps the upload's extension (helps decoders) but only if it is short and alphanumeric.
    private static func safeExtension(from filename: String?) -> String {
        let ext = (filename as NSString?)?.pathExtension.lowercased() ?? ""
        let valid = !ext.isEmpty && ext.count <= 5 && ext.allSatisfy { $0.isLetter || $0.isNumber }
        return valid ? ext : "wav"
    }

    private func send(error message: String, status: Int, reason: String, extra: [String: String] = [:]) {
        send(LocalServerHTTP.jsonResponse(status: status, reason: reason,
                                          object: ["error": ["message": message, "type": "invalid_request_error"]],
                                          extraHeaders: extra))
    }

    private func sendJSON(_ object: [String: Any]) {
        send(LocalServerHTTP.jsonResponse(status: 200, reason: "OK", object: object))
    }

    private func send(_ response: Data) {
        connection.send(content: response, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in self?.close() }
        })
    }
}
