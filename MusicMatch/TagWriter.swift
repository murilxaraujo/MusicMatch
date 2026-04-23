import Foundation
import AVFoundation

struct TagUpdate {
    var title: String?
    var artist: String?
    var albumArtist: String?
    var album: String?
    var year: String?
    var trackNumber: Int?
    var trackTotal: Int?
    var genre: String?
    var artworkJPEG: Data?

    var isEmpty: Bool {
        title == nil && artist == nil && albumArtist == nil && album == nil
            && year == nil && trackNumber == nil && trackTotal == nil
            && genre == nil && artworkJPEG == nil
    }
}

struct TagWriter {
    let ffmpegPath: String?

    func write(_ update: TagUpdate, to file: AudioFile) async throws {
        guard !update.isEmpty else { return }
        switch file.format {
        case .m4a, .mp4:
            try await MP4TagWriter.write(update, to: file)
        case .mp3, .aac, .aiff, .wav:
            // Raw AAC/ADTS, AIFF and WAV don't fit AVAssetExportSession's passthrough cleanly;
            // route everything non-MP4 through ffmpeg to preserve the original container.
            guard let ffmpeg = ffmpegPath else {
                if file.format == .mp3 { throw MusicMatchError.ffmpegMissing }
                throw MusicMatchError.unsupportedFormat(file.format.rawValue)
            }
            try MP3TagWriter(ffmpegPath: ffmpeg).write(update, to: file)
        }
    }
}

// MARK: - MP4 (AAC / M4A / MP4) via AVAssetExportSession

enum MP4TagWriter {
    static func write(_ update: TagUpdate, to file: AudioFile) async throws {
        let asset = AVURLAsset(url: file.url)

        // Load existing metadata so we can preserve fields we aren't changing.
        var keptItems: [AVMetadataItem] = []
        let formats = try await asset.load(.availableMetadataFormats)
        let replacingIds = identifiersBeingReplaced(update)
        for fmt in formats {
            let items = try await asset.loadMetadata(for: fmt)
            for item in items {
                guard let id = item.identifier else { continue }
                if !replacingIds.contains(id.rawValue) {
                    keptItems.append(item)
                }
            }
        }

        var newItems: [AVMetadataItem] = keptItems
        newItems.append(contentsOf: buildItems(update))

        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw MusicMatchError.exportFailed("could not create export session")
        }

        let tempURL = file.url.deletingLastPathComponent()
            .appendingPathComponent(".musicmatch-\(UUID().uuidString).\(file.format.rawValue)")
        exporter.metadata = newItems

        do {
            try await exporter.export(to: tempURL, as: outputFileType(for: file.format))
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw MusicMatchError.exportFailed(error.localizedDescription)
        }

        _ = try FileManager.default.replaceItemAt(file.url, withItemAt: tempURL)
    }

    private static func outputFileType(for format: AudioFormat) -> AVFileType {
        switch format {
        case .mp4: return .mp4
        default:   return .m4a
        }
    }

    private static func identifiersBeingReplaced(_ u: TagUpdate) -> Set<String> {
        var ids: Set<String> = []
        if u.title != nil {
            ids.insert(AVMetadataIdentifier.iTunesMetadataSongName.rawValue)
            ids.insert(AVMetadataIdentifier.commonIdentifierTitle.rawValue)
        }
        if u.artist != nil {
            ids.insert(AVMetadataIdentifier.iTunesMetadataArtist.rawValue)
            ids.insert(AVMetadataIdentifier.commonIdentifierArtist.rawValue)
        }
        if u.albumArtist != nil {
            ids.insert(AVMetadataIdentifier.iTunesMetadataAlbumArtist.rawValue)
        }
        if u.album != nil {
            ids.insert(AVMetadataIdentifier.iTunesMetadataAlbum.rawValue)
            ids.insert(AVMetadataIdentifier.commonIdentifierAlbumName.rawValue)
        }
        if u.year != nil {
            ids.insert(AVMetadataIdentifier.iTunesMetadataReleaseDate.rawValue)
        }
        if u.trackNumber != nil || u.trackTotal != nil {
            ids.insert(AVMetadataIdentifier.iTunesMetadataTrackNumber.rawValue)
        }
        if u.genre != nil {
            ids.insert(AVMetadataIdentifier.iTunesMetadataUserGenre.rawValue)
            ids.insert(AVMetadataIdentifier.iTunesMetadataPredefinedGenre.rawValue)
        }
        if u.artworkJPEG != nil {
            ids.insert(AVMetadataIdentifier.iTunesMetadataCoverArt.rawValue)
            ids.insert(AVMetadataIdentifier.commonIdentifierArtwork.rawValue)
        }
        return ids
    }

    private static func buildItems(_ u: TagUpdate) -> [AVMetadataItem] {
        var items: [AVMetadataItem] = []
        if let s = u.title    { items.append(string(s, id: .iTunesMetadataSongName)) }
        if let s = u.artist   { items.append(string(s, id: .iTunesMetadataArtist)) }
        if let s = u.albumArtist { items.append(string(s, id: .iTunesMetadataAlbumArtist)) }
        if let s = u.album    { items.append(string(s, id: .iTunesMetadataAlbum)) }
        if let s = u.year     { items.append(string(s, id: .iTunesMetadataReleaseDate)) }
        if let s = u.genre    { items.append(string(s, id: .iTunesMetadataUserGenre)) }
        if let data = u.artworkJPEG {
            let art = AVMutableMetadataItem()
            art.identifier = .iTunesMetadataCoverArt
            art.value = data as NSData
            art.dataType = "com.apple.metadata.datatype.JPEG"
            items.append(art)
        }
        if u.trackNumber != nil || u.trackTotal != nil {
            let num = UInt16(u.trackNumber ?? 0)
            let total = UInt16(u.trackTotal ?? 0)
            var bytes: [UInt8] = [0, 0]
            bytes += [UInt8(num >> 8), UInt8(num & 0xFF)]
            bytes += [UInt8(total >> 8), UInt8(total & 0xFF)]
            bytes += [0, 0]
            let track = AVMutableMetadataItem()
            track.identifier = .iTunesMetadataTrackNumber
            track.value = Data(bytes) as NSData
            items.append(track)
        }
        return items
    }

    private static func string(_ value: String, id: AVMetadataIdentifier) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = id
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }
}

// MARK: - MP3 / AIFF / WAV via ffmpeg

struct MP3TagWriter {
    let ffmpegPath: String

    func write(_ update: TagUpdate, to file: AudioFile) throws {
        let srcURL = file.url
        let tempURL = srcURL.deletingLastPathComponent()
            .appendingPathComponent(".musicmatch-\(UUID().uuidString).\(file.format.rawValue)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        var coverURL: URL?
        if let art = update.artworkJPEG {
            let p = FileManager.default.temporaryDirectory
                .appendingPathComponent("musicmatch-cover-\(UUID().uuidString).jpg")
            try art.write(to: p)
            coverURL = p
        }
        defer { if let c = coverURL { try? FileManager.default.removeItem(at: c) } }

        var args: [String] = ["-y", "-hide_banner", "-loglevel", "error", "-i", srcURL.path]
        if let c = coverURL { args += ["-i", c.path] }

        if coverURL != nil {
            args += ["-map", "0:a", "-map", "1:v", "-c", "copy",
                     "-id3v2_version", "3",
                     "-metadata:s:v", "title=Album cover",
                     "-metadata:s:v", "comment=Cover (front)"]
        } else {
            args += ["-map", "0", "-c", "copy", "-id3v2_version", "3"]
        }

        func meta(_ key: String, _ value: String) {
            args += ["-metadata", "\(key)=\(value)"]
        }
        if let s = update.title       { meta("title", s) }
        if let s = update.artist      { meta("artist", s) }
        if let s = update.albumArtist { meta("album_artist", s) }
        if let s = update.album       { meta("album", s) }
        if let s = update.year        { meta("date", s) }
        if let s = update.genre       { meta("genre", s) }
        if let n = update.trackNumber {
            let t = update.trackTotal.map { "\(n)/\($0)" } ?? "\(n)"
            meta("track", t)
        }

        args += [tempURL.path]

        _ = try FFmpeg.run(ffmpegPath, args: args)

        _ = try FileManager.default.replaceItemAt(srcURL, withItemAt: tempURL)
    }
}
