import Foundation

/// Minimal HTTP/1.1 request parsing for the local transcription server. Pure functions, no networking.
struct HTTPRequestHead: Equatable {
    var method: String
    var path: String
    /// Header names are lower-cased.
    var headers: [String: String]

    var contentLength: Int { Int(headers["content-length"] ?? "") ?? 0 }
    var wantsContinue: Bool { headers["expect"]?.lowercased() == "100-continue" }

    /// The multipart boundary from `Content-Type: multipart/form-data; boundary=...`.
    var multipartBoundary: String? {
        guard let type = headers["content-type"], type.lowercased().hasPrefix("multipart/form-data") else { return nil }
        for piece in type.split(separator: ";").dropFirst() {
            let trimmed = piece.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("boundary=") {
                return String(trimmed.dropFirst("boundary=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
        }
        return nil
    }
}

struct MultipartPart {
    var name: String
    var filename: String?
    var data: Data
}

enum LocalServerHTTP {
    private static let headerTerminator = Data("\r\n\r\n".utf8)

    /// Parses the request line and headers. Returns nil while the header block is incomplete; `bodyStart` is the
    /// offset of the first body byte in `data`.
    static func parseHead(_ data: Data) -> (head: HTTPRequestHead, bodyStart: Int)? {
        guard let end = data.range(of: headerTerminator) else { return nil }
        let headText = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self)
        var lines = headText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        // Ignore a query string; routes are matched on the path alone.
        let path = String(requestLine[1]).components(separatedBy: "?").first ?? String(requestLine[1])
        let head = HTTPRequestHead(method: String(requestLine[0]).uppercased(), path: path, headers: headers)
        return (head, data.distance(from: data.startIndex, to: end.upperBound))
    }

    /// Splits a multipart/form-data body into its parts.
    static func parseMultipart(body: Data, boundary: String) -> [MultipartPart] {
        let delimiter = Data("--\(boundary)".utf8)
        let nextDelimiter = Data("\r\n--\(boundary)".utf8)
        let crlf = Data("\r\n".utf8)
        let dashes = Data("--".utf8)

        guard let first = body.range(of: delimiter) else { return [] }
        var cursor = first.upperBound
        var parts: [MultipartPart] = []

        while cursor < body.endIndex {
            // "--" right after a delimiter marks the end of the body.
            if body[cursor...].starts(with: dashes) { break }
            if body[cursor...].starts(with: crlf) { cursor = body.index(cursor, offsetBy: 2) }
            guard let headerEnd = body.range(of: headerTerminator, in: cursor..<body.endIndex) else { break }
            let headerText = String(decoding: body[cursor..<headerEnd.lowerBound], as: UTF8.self)
            let contentStart = headerEnd.upperBound
            guard let next = body.range(of: nextDelimiter, in: contentStart..<body.endIndex) else { break }

            var name = ""
            var filename: String?
            for line in headerText.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("content-disposition") {
                name = dispositionValue("name", in: line) ?? ""
                filename = dispositionValue("filename", in: line)
            }
            parts.append(MultipartPart(name: name, filename: filename, data: Data(body[contentStart..<next.lowerBound])))
            cursor = next.upperBound
        }
        return parts
    }

    private static func dispositionValue(_ key: String, in line: String) -> String? {
        // Matches `key="value"` but not `xkey="value"` (e.g. `filename` when looking for `name`).
        guard let range = line.range(of: "[; ]\(key)=\"", options: .regularExpression) else { return nil }
        let rest = line[range.upperBound...]
        guard let quote = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[rest.startIndex..<quote])
    }

    /// Compares two secrets without stopping at the first difference.
    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var difference = x.count ^ y.count
        for index in 0..<max(x.count, y.count) {
            difference |= Int(index < x.count ? x[index] : 0) ^ Int(index < y.count ? y[index] : 0)
        }
        return difference == 0
    }

    static func response(status: Int, reason: String, contentType: String = "application/json", body: Data, extraHeaders: [String: String] = [:]) -> Data {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n"
        for (name, value) in extraHeaders { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }

    static func jsonResponse(status: Int, reason: String, object: [String: Any], extraHeaders: [String: String] = [:]) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return response(status: status, reason: reason, body: body, extraHeaders: extraHeaders)
    }
}
