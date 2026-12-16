import Foundation
import TinyASR

/// Govori's user-defaults backed TinyASR preferences (the TinyASR package itself has no app settings).
extension TinyASRModel {
    static let userDefaultsKey = "tinyASRModel"
    static let paragraphsKey = "tinyASRParagraphs"
    static let languagesKey = "tinyASRLanguages"

    static var selected: TinyASRModel {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(TinyASRModel.init(rawValue:)) ?? .default
    }

    /// Paragraph / line-break formatting of long dictations. On by default.
    static var paragraphsEnabled: Bool {
        UserDefaults.standard.object(forKey: paragraphsKey) as? Bool ?? true
    }

    /// Comma-separated language codes to restrict recognition to (e.g. "en,ru"), or nil for every language of the
    /// bundle. Restricting avoids similar languages (Russian / Ukrainian) being mixed up.
    static var languages: String? {
        let value = UserDefaults.standard.string(forKey: languagesKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty ?? true) ? nil : value
    }

    /// Files this bundle needs on disk (the TinyASR package downloads them on first use).
    func requiredFiles(paragraphs: Bool) -> [String] {
        ["\(rawValue).tzf", "silero_vad.onnx"] + (paragraphs ? ["tinypar.tpar"] : [])
    }

    /// Whether everything needed to run this bundle is already downloaded into `directory`.
    func isDownloaded(in directory: URL = Constants.modelsDirectory.appendingPathComponent("tinyasr", isDirectory: true),
                      paragraphs: Bool = TinyASRModel.paragraphsEnabled) -> Bool {
        requiredFiles(paragraphs: paragraphs).allSatisfy {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }
}
