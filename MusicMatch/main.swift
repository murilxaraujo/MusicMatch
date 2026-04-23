import Foundation

// MARK: - CLI options

struct CLIOptions {
    var folder: URL
    var reprocess = false
    var retryFailed = false
    var force = false
    var forceArt = false
    var dryRun = false
    var verbose = false
    var formats: Set<AudioFormat> = AudioFormat.all
}

enum CLI {
    static func printUsage() {
        let text = """
        MusicMatch — fill missing album metadata via ShazamKit.

        Usage:
          MusicMatch <folder> [flags]

        Flags:
          --reprocess       Re-process files already marked (skip nothing).
          --retry-failed    Retry files previously marked as unmatched.
          --force           Overwrite existing album/year/track/genre/artist/title.
          --force-art       Overwrite existing cover art.
          --dry-run         Identify + resolve but don't write files.
          --verbose         Verbose per-file output.
          --formats=a,b,c   Restrict scan to these extensions (default: mp3,m4a,aac,aiff,wav,mp4).
          -h, --help        Show this help.
        """
        print(text)
    }

    static func parse(_ argv: [String]) throws -> CLIOptions {
        var folder: URL?
        var opts = CLIOptions(folder: URL(fileURLWithPath: "."))
        var i = 1
        while i < argv.count {
            let arg = argv[i]
            switch arg {
            case "-h", "--help":
                printUsage()
                exit(0)
            case "--reprocess":    opts.reprocess = true
            case "--retry-failed": opts.retryFailed = true
            case "--force":        opts.force = true
            case "--force-art":    opts.forceArt = true
            case "--dry-run":      opts.dryRun = true
            case "--verbose", "-v": opts.verbose = true
            default:
                if arg.hasPrefix("--formats=") {
                    let list = String(arg.dropFirst("--formats=".count))
                    let parsed = list.split(separator: ",").compactMap {
                        AudioFormat(rawValue: $0.lowercased())
                    }
                    if parsed.isEmpty {
                        throw MusicMatchError.invalidArgument("no valid extensions in --formats")
                    }
                    opts.formats = Set(parsed)
                } else if arg.hasPrefix("-") {
                    throw MusicMatchError.invalidArgument("unknown flag: \(arg)")
                } else if folder == nil {
                    folder = URL(fileURLWithPath: (arg as NSString).expandingTildeInPath)
                } else {
                    throw MusicMatchError.invalidArgument("unexpected positional: \(arg)")
                }
            }
            i += 1
        }
        guard let f = folder else {
            printUsage()
            throw MusicMatchError.invalidArgument("folder path is required")
        }
        opts.folder = f
        return opts
    }
}

// MARK: - Pipeline

struct Summary {
    var scanned = 0
    var skippedAlreadyProcessed = 0
    var skippedAlreadyComplete = 0
    var matched = 0
    var noMatch = 0
    var updated = 0
    var errors = 0
}

func run(options: CLIOptions, log: Logger) async -> Summary {
    var summary = Summary()

    let scanner = Scanner(options: ScannerOptions(allowedFormats: options.formats))
    let files: [AudioFile]
    do {
        files = try scanner.scan(folder: options.folder)
    } catch {
        log.error("\(error)")
        return summary
    }

    log.info("Found \(files.count) audio file(s) in \(options.folder.path)")
    summary.scanned = files.count
    if files.isEmpty { return summary }

    let ffmpegPath = FFmpeg.locate()
    if ffmpegPath == nil {
        log.warn("ffmpeg not found on PATH — .mp3/.wav/.aiff files will fail to write. brew install ffmpeg")
    }

    let matcher = ShazamMatcher()
    let itunes = ITunesLookup()
    let writer = TagWriter(ffmpegPath: ffmpegPath)

    for (idx, file) in files.enumerated() {
        let n = idx + 1
        do {
            // 1) xattr gate
            if let marker = MarkerIO.read(at: file.path) {
                if marker.matched, !options.reprocess {
                    log.progress(index: n, total: files.count, message: "\(file.name) — already processed, skip")
                    summary.skippedAlreadyProcessed += 1
                    continue
                }
                if !marker.matched, !options.retryFailed, !options.reprocess {
                    log.progress(index: n, total: files.count, message: "\(file.name) — previously unmatched, skip (use --retry-failed)")
                    summary.skippedAlreadyProcessed += 1
                    continue
                }
            }

            // 2) Read current tags
            let current = try await file.readTags()

            // 3) If complete and no force, just mark & skip
            if current.isComplete, !options.force, !options.forceArt {
                log.progress(index: n, total: files.count, message: "\(file.name) — already complete, marking")
                if !options.dryRun {
                    try MarkerIO.write(.now(matched: true, source: "pre-existing"), at: file.path)
                }
                summary.skippedAlreadyComplete += 1
                continue
            }

            log.progress(index: n, total: files.count, message: "\(file.name) — matching…")

            // 4) Shazam
            let match = try await matcher.match(file: file.url)
            guard let match else {
                log.warn("  no Shazam match for \(file.name)")
                if !options.dryRun {
                    try MarkerIO.write(.now(matched: false), at: file.path)
                }
                summary.noMatch += 1
                continue
            }
            summary.matched += 1
            log.detail("matched: \(match.title ?? "?") — \(match.artist ?? "?")")

            // 5) iTunes lookup for album + track info
            var itunesTrack: ITunesTrack?
            if let id = match.appleMusicID {
                itunesTrack = try? await itunes.lookup(appleMusicID: id)
            }
            if itunesTrack == nil,
               let artist = match.artist, let title = match.title {
                itunesTrack = try? await itunes.search(artist: artist, title: title)
            }
            if itunesTrack == nil {
                log.warn("  iTunes lookup returned nothing; will still tag what Shazam gave us")
            } else if let album = itunesTrack?.collectionName {
                log.detail("album: \(album)")
            }

            // 6) Fetch artwork (prefer iTunes 600px; fallback to Shazam URL)
            var artworkData: Data?
            if (options.forceArt || !current.hasArtwork) {
                let urlString = itunesTrack?.artworkUrl100 ?? match.artworkURL?.absoluteString
                if let urlString {
                    do {
                        artworkData = try await itunes.fetchArtwork(from: urlString, preferSize: 600)
                        log.detail("artwork: \(artworkData?.count ?? 0) bytes")
                    } catch {
                        log.warn("  artwork download failed: \(error)")
                    }
                }
            }

            // 7) Build update — only fill missing fields unless --force
            let update = buildUpdate(current: current,
                                     match: match,
                                     itunes: itunesTrack,
                                     artwork: artworkData,
                                     force: options.force,
                                     forceArt: options.forceArt)
            if update.isEmpty {
                log.detail("nothing to update")
            } else if options.dryRun {
                log.detail("[dry-run] would write: \(describe(update))")
            } else {
                try await writer.write(update, to: file)
                summary.updated += 1
                log.success("\(file.name) — tags written")
            }

            if !options.dryRun {
                try MarkerIO.write(.now(matched: true), at: file.path)
            }
        } catch {
            summary.errors += 1
            log.error("  \(file.name): \(error)")
        }
    }

    return summary
}

private func buildUpdate(current: CurrentTags,
                         match: ShazamResult,
                         itunes: ITunesTrack?,
                         artwork: Data?,
                         force: Bool,
                         forceArt: Bool) -> TagUpdate {
    var u = TagUpdate()

    func fill<T>(_ dst: inout T?, current: T?, new: T?) {
        guard let new else { return }
        if force || current == nil { dst = new }
    }
    func fillString(_ dst: inout String?, current: String?, new: String?) {
        guard let new, !new.isEmpty else { return }
        if force || current?.isEmpty != false { dst = new }
    }

    fillString(&u.title, current: current.title, new: itunes?.trackName ?? match.title)
    fillString(&u.artist, current: current.artist, new: itunes?.artistName ?? match.artist)
    fillString(&u.albumArtist, current: current.albumArtist, new: itunes?.collectionArtistName ?? itunes?.artistName ?? match.artist)
    fillString(&u.album, current: current.album, new: itunes?.collectionName)
    fillString(&u.year, current: current.year, new: itunes?.year)
    fillString(&u.genre, current: current.genre, new: itunes?.primaryGenreName ?? match.genres.first)

    if let tn = itunes?.trackNumber, (force || current.trackNumber == nil) {
        u.trackNumber = tn
    }
    if let tt = itunes?.trackCount, (force || current.trackTotal == nil) {
        u.trackTotal = tt
    }

    if let art = artwork, (forceArt || !current.hasArtwork) {
        u.artworkJPEG = art
    }

    return u
}

private func describe(_ u: TagUpdate) -> String {
    var parts: [String] = []
    if let s = u.title { parts.append("title=\(s)") }
    if let s = u.artist { parts.append("artist=\(s)") }
    if let s = u.album { parts.append("album=\(s)") }
    if let s = u.albumArtist { parts.append("albumArtist=\(s)") }
    if let s = u.year { parts.append("year=\(s)") }
    if let s = u.genre { parts.append("genre=\(s)") }
    if let n = u.trackNumber {
        let t = u.trackTotal.map { "\(n)/\($0)" } ?? "\(n)"
        parts.append("track=\(t)")
    }
    if let a = u.artworkJPEG { parts.append("artwork=\(a.count)B") }
    return parts.joined(separator: ", ")
}

// MARK: - Entry

let opts: CLIOptions
do {
    opts = try CLI.parse(CommandLine.arguments)
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(2)
}

let log = Logger(verbose: opts.verbose)

let sem = DispatchSemaphore(value: 0)
var result = Summary()
Task {
    result = await run(options: opts, log: log)
    sem.signal()
}
sem.wait()

log.info("Done — scanned:\(result.scanned) updated:\(result.updated) matched:\(result.matched) no-match:\(result.noMatch) already-processed:\(result.skippedAlreadyProcessed) already-complete:\(result.skippedAlreadyComplete) errors:\(result.errors)")
exit(result.errors == 0 ? 0 : 1)
