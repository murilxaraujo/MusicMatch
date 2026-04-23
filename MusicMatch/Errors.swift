import Foundation

enum MusicMatchError: Error, CustomStringConvertible {
    case folderNotFound(String)
    case notADirectory(String)
    case unsupportedFormat(String)
    case audioFileOpenFailed(String, underlying: Error)
    case shazamSignatureFailed(Error)
    case shazamSessionError(Error)
    case itunesLookupFailed(String)
    case itunesDecodeFailed(Error)
    case artworkDownloadFailed(URL, Error)
    case ffmpegMissing
    case ffmpegFailed(exitCode: Int32, stderr: String)
    case exportFailed(String)
    case xattrFailed(errno: Int32, operation: String)
    case invalidArgument(String)

    var description: String {
        switch self {
        case .folderNotFound(let p): return "Folder not found: \(p)"
        case .notADirectory(let p): return "Not a directory: \(p)"
        case .unsupportedFormat(let ext): return "Unsupported format: .\(ext)"
        case .audioFileOpenFailed(let p, let e): return "Failed to open audio file \(p): \(e)"
        case .shazamSignatureFailed(let e): return "Signature generation failed: \(e)"
        case .shazamSessionError(let e): return "Shazam match failed: \(e)"
        case .itunesLookupFailed(let s): return "iTunes lookup failed: \(s)"
        case .itunesDecodeFailed(let e): return "iTunes response decode failed: \(e)"
        case .artworkDownloadFailed(let url, let e): return "Artwork download failed (\(url)): \(e)"
        case .ffmpegMissing: return "ffmpeg not found on PATH — install with: brew install ffmpeg"
        case .ffmpegFailed(let code, let err): return "ffmpeg failed (exit \(code)): \(err)"
        case .exportFailed(let s): return "Tag export failed: \(s)"
        case .xattrFailed(let e, let op): return "xattr \(op) failed (errno \(e))"
        case .invalidArgument(let s): return "Invalid argument: \(s)"
        }
    }
}
