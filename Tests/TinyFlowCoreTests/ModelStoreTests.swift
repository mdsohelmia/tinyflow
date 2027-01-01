import CryptoKit
import Foundation
import SpeechEngine
import Testing
import zlib
@testable import TinyFlowCore

@Suite struct ModelStoreTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "ModelStoreTests-\(UUID())")

    @Test func downloadUnpacksAndReportsReady() async throws {
        let server = FakeDownloader()
        let store = makeStore(server)
        #expect(await store.files(for: .banglaMixed) == nil)

        let progress = Recorder<Double>()
        try await store.download(for: .banglaMixed) { progress.append($0) }

        let files = try #require(await store.files(for: .banglaMixed))
        #expect(try Data(contentsOf: files.recognizer) == FakeDownloader.bangla)
        #expect(try Data(contentsOf: files.vad) == FakeDownloader.vad)
        #expect(progress.values.last == 1)
        #expect(progress.values == progress.values.sorted())
        #expect(await store.missingDownloadBytes(for: .banglaMixed) == 0)
    }

    @Test func badChecksumLeavesNothingBehind() async throws {
        let server = FakeDownloader(tamper: true)
        let store = makeStore(server)
        await #expect(throws: ModelStoreError.checksumMismatch) {
            try await store.download(for: .banglaMixed) { _ in }
        }
        #expect(installedNames() == [])
        #expect(server.leftoverFiles == [])
    }

    @Test func truncatedFileCountsAsMissing() async throws {
        let store = makeStore(FakeDownloader())
        try await store.download(for: .banglaMixed) { _ in }
        let model = directory.appending(path: "bn.test")
        try FakeDownloader.bangla.dropLast().write(to: model)

        #expect(await store.files(for: .banglaMixed) == nil)
        #expect(await store.missingDownloadBytes(for: .banglaMixed) == Int64(gzip(FakeDownloader.bangla).count))

        try await store.download(for: .banglaMixed) { _ in }
        #expect(try Data(contentsOf: model) == FakeDownloader.bangla)
    }

    @Test func sharedVADIsDownloadedOnce() async throws {
        let server = FakeDownloader()
        let store = makeStore(server)
        try await store.download(for: .banglaMixed) { _ in }
        try await store.download(for: .english) { _ in }
        #expect(server.requested.values.sorted() == ["bn.test.gz", "en.test.gz", "vad.test.gz"])
    }

    @Test func cancelledDownloadLeavesNothingBehind() async throws {
        let server = FakeDownloader(hang: true)
        let store = makeStore(server)
        let task = Task { try await store.download(for: .banglaMixed) { _ in } }
        while server.requested.values.isEmpty { await Task.yield() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(installedNames() == [])
    }

    @Test func removingARecognizerKeepsTheVAD() async throws {
        let store = makeStore(FakeDownloader())
        try await store.download(for: .banglaMixed) { _ in }
        await store.removeRecognizer(for: .banglaMixed)
        #expect(await store.files(for: .banglaMixed) == nil)
        #expect(installedNames() == ["vad.test"])
    }

    @Test func manifestMatchesSpec() {
        #expect(ModelAsset.required(for: .banglaMixed) == [.bangla, .vad])
        #expect(ModelAsset.required(for: .english) == [.english, .vad])
        #expect(ModelAsset.bangla == ModelAsset(name: "bn.tzf", downloadBytes: 35_834_382, sha256: "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791", unpackedBytes: 40_115_488))
        #expect(ModelAsset.english == ModelAsset(name: "en-ru-uk.tzf", downloadBytes: 33_400_935, sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", unpackedBytes: 38_257_705))
        #expect(ModelAsset.vad == ModelAsset(name: "silero_vad.onnx", downloadBytes: 1_936_861, sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", unpackedBytes: 2_204_103))
        #expect(ModelAsset.bangla.url.absoluteString == "https://huggingface.co/TelegramMessenger/TinyASR/resolve/688bb321efd4609a4ff1378647faba0a6ce4e48e/models/bn.tzf.gz")
    }

    /// Downloads about 71 MB into the real model folder, where the engine tests and the app find it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TINYFLOW_NETWORK_TESTS"] == "1"))
    func realDownload() async throws {
        let store = ModelStore()
        async let bangla: Void = store.download(for: .banglaMixed) { _ in }
        async let english: Void = store.download(for: .english) { _ in }
        _ = try await (bangla, english)
        #expect(await store.files(for: .banglaMixed) != nil)
        #expect(await store.files(for: .english) != nil)
    }

    private func makeStore(_ downloader: FakeDownloader) -> ModelStore {
        let vad = asset("vad.test", FakeDownloader.vad)
        return ModelStore(directory: directory, downloader: downloader) {
            [$0 == .english ? asset("en.test", FakeDownloader.english) : asset("bn.test", FakeDownloader.bangla), vad]
        }
    }

    private func installedNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }
}

private func asset(_ name: String, _ content: Data) -> ModelAsset {
    let packed = gzip(content)
    let hash = SHA256.hash(data: packed).map { String(format: "%02x", $0) }.joined()
    return ModelAsset(name: name, downloadBytes: Int64(packed.count), sha256: hash, unpackedBytes: Int64(content.count))
}

private func gzip(_ data: Data) -> Data {
    let url = FileManager.default.temporaryDirectory.appending(path: "gzip-\(UUID())")
    defer { try? FileManager.default.removeItem(at: url) }
    let file = gzopen(url.path, "wb")
    data.withUnsafeBytes { _ = gzwrite(file, $0.baseAddress, UInt32($0.count)) }
    gzclose(file)
    return try! Data(contentsOf: url)
}

final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value] = []
    var values: [Value] { lock.withLock { storage } }
    func append(_ value: Value) { lock.withLock { storage.append(value) } }
}

private final class FakeDownloader: Downloading {
    static let bangla = Data("বাংলা model ".utf8) + Data(repeating: 7, count: 300_000)
    static let english = Data("english model".utf8)
    static let vad = Data("vad".utf8)

    let requested = Recorder<String>()
    private let served = Recorder<URL>()
    private let tamper: Bool
    private let hang: Bool

    init(tamper: Bool = false, hang: Bool = false) {
        self.tamper = tamper
        self.hang = hang
    }

    var leftoverFiles: [URL] { served.values.filter { FileManager.default.fileExists(atPath: $0.path) } }

    func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let name = url.lastPathComponent
        requested.append(name)
        if hang { try await Task.sleep(for: .seconds(60)) }
        var data = gzip(name == "bn.test.gz" ? Self.bangla : name == "en.test.gz" ? Self.english : Self.vad)
        if tamper { data[data.count / 2] ^= 1 }
        let file = FileManager.default.temporaryDirectory.appending(path: "fake-\(UUID())")
        try data.write(to: file)
        served.append(file)
        progress(Int64(data.count / 2))
        progress(Int64(data.count))
        return file
    }
}
