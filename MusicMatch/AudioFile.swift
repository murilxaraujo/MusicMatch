import Foundation
import AVFoundation

enum AudioFormat: String {
    case mp3, m4a, aac, aiff, wav, mp4

    static let all: Set<AudioFormat> = [.mp3, .m4a, .aac, .aiff, .wav, .mp4]

    init?(extension ext: String) {
        self.init(rawValue: ext.lowercased())
    }

    var usesMP4Container: Bool {
        switch self {
        case .m4a, .aac, .mp4: return true
        case .mp3, .aiff, .wav: return false
        }
    }
}

struct CurrentTags {
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var year: String?
    var trackNumber: Int?
    var trackTotal: Int?
    var genre: String?
    var hasArtwork: Bool

    var hasAlbum: Bool { album?.isEmpty == false }
    var isComplete: Bool { hasAlbum && hasArtwork }
}

struct AudioFile {
    let url: URL
    let format: AudioFormat

    var path: String { url.path }
    var name: String { url.lastPathComponent }

    init?(url: URL) {
        guard let fmt = AudioFormat(extension: url.pathExtension) else { return nil }
        self.url = url
        self.format = fmt
    }

    /// Reads existing metadata via AVFoundation.
    func readTags() async throws -> CurrentTags {
        let asset = AVURLAsset(url: url)
        let commonMetadata = try await asset.load(.commonMetadata)
        let allFormats = try await asset.load(.availableMetadataFormats)

        var tags = CurrentTags(hasArtwork: false)

        for item in commonMetadata {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle:
                tags.title = try await item.load(.stringValue)
            case .commonKeyArtist:
                tags.artist = try await item.load(.stringValue)
            case .commonKeyAlbumName:
                tags.album = try await item.load(.stringValue)
            case .commonKeyArtwork:
                if (try? await item.load(.dataValue)) != nil { tags.hasArtwork = true }
            case .commonKeyType:
                tags.genre = try await item.load(.stringValue)
            default:
                break
            }
        }

        // Format-specific scan for fields that commonMetadata doesn't expose (track, year, albumArtist, genre).
        for fmt in allFormats {
            let items = try await asset.loadMetadata(for: fmt)
            for item in items {
                guard let idObj = item.identifier else { continue }
                let id = idObj.rawValue
                switch id {
                case AVMetadataIdentifier.iTunesMetadataAlbumArtist.rawValue,
                     AVMetadataIdentifier.id3MetadataBand.rawValue:
                    if tags.albumArtist == nil {
                        tags.albumArtist = try await item.load(.stringValue)
                    }
                case AVMetadataIdentifier.iTunesMetadataReleaseDate.rawValue,
                     AVMetadataIdentifier.id3MetadataDate.rawValue,
                     AVMetadataIdentifier.id3MetadataYear.rawValue,
                     AVMetadataIdentifier.id3MetadataRecordingTime.rawValue:
                    if tags.year == nil,
                       let s = try await item.load(.stringValue) {
                        tags.year = String(s.prefix(4))
                    }
                case AVMetadataIdentifier.iTunesMetadataUserGenre.rawValue,
                     AVMetadataIdentifier.iTunesMetadataPredefinedGenre.rawValue,
                     AVMetadataIdentifier.id3MetadataContentType.rawValue:
                    if tags.genre == nil {
                        tags.genre = try await item.load(.stringValue)
                    }
                case AVMetadataIdentifier.iTunesMetadataTrackNumber.rawValue,
                     AVMetadataIdentifier.id3MetadataTrackNumber.rawValue:
                    if let (num, total) = try? await parseTrack(item) {
                        tags.trackNumber = num
                        tags.trackTotal = total
                    }
                case AVMetadataIdentifier.iTunesMetadataCoverArt.rawValue,
                     AVMetadataIdentifier.id3MetadataAttachedPicture.rawValue:
                    if (try? await item.load(.dataValue)) != nil { tags.hasArtwork = true }
                default:
                    break
                }
            }
        }

        return tags
    }

    private func parseTrack(_ item: AVMetadataItem) async throws -> (Int, Int?) {
        if let s = try? await item.load(.stringValue), !s.isEmpty {
            let parts = s.split(separator: "/")
            let num = Int(parts[0]) ?? 0
            let total = parts.count > 1 ? Int(parts[1]) : nil
            return (num, total)
        }
        if let d = try? await item.load(.dataValue), d.count >= 6 {
            // iTunes atom: 4-byte pad, 2-byte track (BE), 2-byte total (BE).
            let bytes = [UInt8](d)
            let track = Int(bytes[2]) << 8 | Int(bytes[3])
            let total = bytes.count >= 6 ? (Int(bytes[4]) << 8 | Int(bytes[5])) : 0
            return (track, total == 0 ? nil : total)
        }
        return (0, nil)
    }
}
