import Foundation

struct ScannerOptions {
    var allowedFormats: Set<AudioFormat> = AudioFormat.all
    var followSymlinks: Bool = false
}

struct Scanner {
    var options: ScannerOptions

    func scan(folder: URL) throws -> [AudioFile] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) else {
            throw MusicMatchError.folderNotFound(folder.path)
        }
        guard isDir.boolValue else {
            throw MusicMatchError.notADirectory(folder.path)
        }

        var results: [AudioFile] = []
        var opts: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !options.followSymlinks {
            // No explicit "don't follow symlinks" option; check manually below.
        }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .nameKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys, options: opts
        ) else { return [] }

        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: Set(keys))
            if !options.followSymlinks, values.isSymbolicLink == true { continue }
            guard values.isRegularFile == true else { continue }
            guard let audio = AudioFile(url: url) else { continue }
            guard options.allowedFormats.contains(audio.format) else { continue }
            results.append(audio)
        }

        results.sort { $0.url.path < $1.url.path }
        return results
    }
}
