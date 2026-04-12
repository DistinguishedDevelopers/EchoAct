import Foundation

enum Constants {
    static let appSupportDirectory: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EchoAct", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let configFileURL = appSupportDirectory.appendingPathComponent("config.json")
    static let modelsDirectory = appSupportDirectory.appendingPathComponent("Models", isDirectory: true)
}
