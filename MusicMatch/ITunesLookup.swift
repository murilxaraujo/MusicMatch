import Foundation

struct ITunesTrack: Codable {
    let trackId: Int?
    let trackName: String?
    let artistName: String?
    let collectionName: String?          // album
    let collectionArtistName: String?    // album artist
    let trackNumber: Int?
    let trackCount: Int?
    let discNumber: Int?
    let discCount: Int?
    let releaseDate: String?             // ISO 8601
    let primaryGenreName: String?
    let artworkUrl100: String?
    let artworkUrl60: String?
}

private struct ITunesResponse: Codable {
    let resultCount: Int
    let results: [ITunesTrack]
}

actor ITunesLookup {
    private let session: URLSession
    private let minInterval: TimeInterval
    private var lastRequest: Date = .distantPast

    init(minInterval: TimeInterval = 0.25) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: cfg)
        self.minInterval = minInterval
    }

    func lookup(appleMusicID: String) async throws -> ITunesTrack? {
        var comps = URLComponents(string: "https://itunes.apple.com/lookup")!
        comps.queryItems = [
            URLQueryItem(name: "id", value: appleMusicID),
            URLQueryItem(name: "entity", value: "song"),
        ]
        guard let url = comps.url else { return nil }
        let response = try await fetch(url)
        return response.results.first { $0.trackId != nil }
            ?? response.results.first
    }

    func search(artist: String, title: String) async throws -> ITunesTrack? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        guard let url = comps.url else { return nil }
        let response = try await fetch(url)
        let needleTitle = title.lowercased()
        return response.results.first { ($0.trackName ?? "").lowercased().contains(needleTitle) }
            ?? response.results.first
    }

    func fetchArtwork(from urlString: String, preferSize: Int = 600) async throws -> Data {
        let upscaled = upscale(urlString, to: preferSize)
        guard let url = URL(string: upscaled) else {
            throw MusicMatchError.artworkDownloadFailed(
                URL(string: urlString) ?? URL(fileURLWithPath: "/"),
                NSError(domain: "MusicMatch.iTunes", code: 1))
        }
        try await throttle()
        do {
            let (data, resp) = try await session.data(from: url)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                throw NSError(domain: "MusicMatch.iTunes", code: http.statusCode,
                              userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
            }
            return data
        } catch {
            throw MusicMatchError.artworkDownloadFailed(url, error)
        }
    }

    /// Upgrade iTunes artwork URL (e.g. 100x100bb.jpg → 600x600bb.jpg).
    private func upscale(_ urlString: String, to size: Int) -> String {
        let pattern = #"/\d+x\d+bb(-\d+)?\.(jpg|jpeg|png)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return urlString }
        let range = NSRange(urlString.startIndex..., in: urlString)
        let replacement = "/\(size)x\(size)bb.jpg"
        return regex.stringByReplacingMatches(in: urlString, range: range, withTemplate: replacement)
    }

    private func fetch(_ url: URL) async throws -> ITunesResponse {
        try await throttle()
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await session.data(from: url)
        } catch {
            throw MusicMatchError.itunesLookupFailed("network: \(error.localizedDescription)")
        }
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw MusicMatchError.itunesLookupFailed("HTTP \(http.statusCode)")
        }
        do {
            return try JSONDecoder().decode(ITunesResponse.self, from: data)
        } catch {
            throw MusicMatchError.itunesDecodeFailed(error)
        }
    }

    private func throttle() async throws {
        let elapsed = Date().timeIntervalSince(lastRequest)
        if elapsed < minInterval {
            let wait = minInterval - elapsed
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        lastRequest = Date()
    }
}

extension ITunesTrack {
    /// Returns the 4-digit year from `releaseDate` (ISO 8601) if available.
    var year: String? {
        guard let rd = releaseDate, rd.count >= 4 else { return nil }
        return String(rd.prefix(4))
    }
}
