import Foundation
import Darwin

struct ProcessedMarker: Codable {
    static let xattrName = "com.musicmatch.processed"
    static let currentVersion = 1

    var v: Int = currentVersion
    var date: String
    var matched: Bool
    var source: String

    static func now(matched: Bool, source: String = "shazam+itunes") -> ProcessedMarker {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return ProcessedMarker(v: currentVersion, date: iso.string(from: Date()), matched: matched, source: source)
    }
}

enum XAttr {
    static func read(at path: String, name: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        let got = getxattr(path, name, &buf, size, 0, 0)
        guard got == size else { return nil }
        return Data(buf)
    }

    static func write(at path: String, name: String, data: Data) throws {
        let rc = data.withUnsafeBytes { ptr -> Int32 in
            setxattr(path, name, ptr.baseAddress, data.count, 0, 0)
        }
        if rc != 0 {
            throw MusicMatchError.xattrFailed(errno: errno, operation: "set \(name)")
        }
    }

    @discardableResult
    static func remove(at path: String, name: String) -> Bool {
        removexattr(path, name, 0) == 0
    }
}

enum MarkerIO {
    static func read(at path: String) -> ProcessedMarker? {
        guard let data = XAttr.read(at: path, name: ProcessedMarker.xattrName) else { return nil }
        return try? JSONDecoder().decode(ProcessedMarker.self, from: data)
    }

    static func write(_ marker: ProcessedMarker, at path: String) throws {
        let data = try JSONEncoder().encode(marker)
        try XAttr.write(at: path, name: ProcessedMarker.xattrName, data: data)
    }
}
