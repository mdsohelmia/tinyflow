import Foundation
import zlib

/// Unpacks a gzip file piece by piece, so neither file is held in memory.
func gunzip(_ source: URL, to destination: URL) throws {
    guard let input = gzopen(source.path, "rb") else { throw ModelStoreError.unpackFailed }
    var isOpen = true
    defer { if isOpen { gzclose(input) } }

    guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
        throw ModelStoreError.unpackFailed
    }
    let output = try FileHandle(forWritingTo: destination)
    defer { try? output.close() }

    var buffer = [UInt8](repeating: 0, count: 1 << 18)
    while true {
        let count = gzread(input, &buffer, UInt32(buffer.count))
        guard count >= 0 else { throw ModelStoreError.unpackFailed }
        if count == 0 { break }
        try output.write(contentsOf: buffer[..<Int(count)])
    }
    // gzclose reports a file that ended in the middle of its data.
    isOpen = false
    guard gzclose(input) == Z_OK else { throw ModelStoreError.unpackFailed }
}
