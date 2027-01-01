import CryptoKit
import Foundation
import SpeechEngine

public struct ModelAsset: Equatable, Sendable {
    public let name: String
    public let downloadBytes: Int64
    /// SHA-256 of the gzipped download.
    public let sha256: String
    public let unpackedBytes: Int64

    var url: URL {
        URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/688bb321efd4609a4ff1378647faba0a6ce4e48e/models/\(name).gz")!
    }

    static let bangla = ModelAsset(
        name: "bn.tzf", downloadBytes: 35_834_382,
        sha256: "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791", unpackedBytes: 40_115_488)
    static let english = ModelAsset(
        name: "en-ru-uk.tzf", downloadBytes: 33_400_935,
        sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", unpackedBytes: 38_257_705)
    static let vad = ModelAsset(
        name: "silero_vad.onnx", downloadBytes: 1_936_861,
        sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", unpackedBytes: 2_204_103)

    /// The recognizer first, then the voice detector every language shares.
    static func required(for language: DictationLanguage) -> [ModelAsset] {
        switch language {
        case .banglaMixed: [.bangla, .vad]
        case .english: [.english, .vad]
        }
    }
}

public enum ModelStoreError: Error, Equatable {
    case checksumMismatch, unpackFailed, downloadFailed
}

/// Keeps model files on disk. Nothing is downloaded unless `download` is called.
public actor ModelStore {
    public static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "TinyFlow/Models", directoryHint: .isDirectory)
    }

    private let directory: URL
    private let downloader: any Downloading
    private let assets: @Sendable (DictationLanguage) -> [ModelAsset]

    public init(directory: URL = ModelStore.defaultDirectory, downloader: any Downloading = URLSessionDownloader()) {
        self.init(directory: directory, downloader: downloader, assets: ModelAsset.required)
    }

    init(
        directory: URL, downloader: any Downloading,
        assets: @escaping @Sendable (DictationLanguage) -> [ModelAsset]
    ) {
        self.directory = directory
        self.downloader = downloader
        self.assets = assets
    }

    public func files(for language: DictationLanguage) -> ModelFiles? {
        guard missing(for: language).isEmpty else { return nil }
        let urls = assets(language).map(location)
        return ModelFiles(recognizer: urls[0], vad: urls[1])
    }

    public func missingDownloadBytes(for language: DictationLanguage) -> Int64 {
        missing(for: language).reduce(0) { $0 + $1.downloadBytes }
    }

    public func download(
        for language: DictationLanguage, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let needed = missing(for: language)
        let total = Double(needed.reduce(0) { $0 + $1.downloadBytes })
        var finished: Int64 = 0
        for asset in needed {
            let before = finished
            try await install(asset) { progress(min(Double(before + $0) / total, 1)) }
            finished += asset.downloadBytes
        }
        progress(1)
    }

    /// Removes files that could not be loaded, so they can be downloaded again. Any of them may be the bad one.
    public func removeFiles(for language: DictationLanguage) {
        for asset in assets(language) { try? FileManager.default.removeItem(at: location(asset)) }
    }

    private func install(_ asset: ModelAsset, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let packed: URL
        do {
            packed = try await downloader.download(asset.url, progress: progress)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ModelStoreError.downloadFailed
        }
        defer { try? FileManager.default.removeItem(at: packed) }
        try Task.checkCancellation()
        guard try sha256(of: packed) == asset.sha256 else { throw ModelStoreError.checksumMismatch }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // A temporary folder on the same volume as the models, which the final move needs.
        let workspace = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let unpacked = workspace.appending(path: asset.name)
        try gunzip(packed, to: unpacked)
        guard size(of: unpacked) == asset.unpackedBytes else { throw ModelStoreError.unpackFailed }
        _ = try FileManager.default.replaceItemAt(location(asset), withItemAt: unpacked)
    }

    private func missing(for language: DictationLanguage) -> [ModelAsset] {
        assets(language).filter { size(of: location($0)) != $0.unpackedBytes }
    }

    private func location(_ asset: ModelAsset) -> URL { directory.appending(path: asset.name) }

    private func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int64
    }

    private func sha256(of url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
