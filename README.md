# MusicMatch

A macOS command-line tool that fills in missing **album names** and **cover art** on your local music files using Apple's **ShazamKit**. Born out of reviving an old iPod Classic whose library had grown messy over the years.

Point it at a folder. It walks every audio file, identifies each song via ShazamKit, resolves the album via the iTunes Search API, writes the tags back to the file, and marks the file as processed so future runs over the same folder only touch new or still-incomplete files.

## Features

- Uses **ShazamKit** for recognition — no API keys, no accounts.
- Only touches fields that are missing (won't stomp on curated tags unless you pass `--force`).
- Embeds 600 × 600 cover art from the iTunes artwork CDN.
- Marks processed files with an extended attribute (`xattr`) so re-runs over the same folder skip what's already done.
- Supports `.mp3`, `.m4a`, `.aac`, `.mp4`, `.aiff`, `.wav`.
- No re-encoding — `.m4a` uses AVFoundation passthrough export, `.mp3` uses `ffmpeg -c copy`.

## Requirements

- macOS 26.4+ (recent ShazamKit APIs).
- Xcode 26.4+ to build.
- [`ffmpeg`](https://ffmpeg.org) on `PATH` for `.mp3`/`.aac`/`.aiff`/`.wav` tag writing:
  ```
  brew install ffmpeg
  ```
  Not needed if your library is exclusively `.m4a`/`.mp4`.

## Build

```
git clone <this-repo>
cd MusicMatch
xcodebuild -project MusicMatch.xcodeproj -scheme MusicMatch -configuration Release build
```

The binary lands in Xcode's DerivedData:
```
~/Library/Developer/Xcode/DerivedData/MusicMatch-*/Build/Products/Release/MusicMatch
```

Copy it anywhere on your `PATH` (e.g. `~/bin/MusicMatch`).

### ShazamKit entitlement

The project is configured with the `com.apple.developer.shazamkit` entitlement (`MusicMatch/MusicMatch.entitlements`). When you first build, Xcode's automatic signing provisions it against your Apple ID / team. If ShazamKit match calls return empty results:

1. Open the project in Xcode.
2. Target → **Signing & Capabilities**.
3. Confirm a signing team is selected and **ShazamKit** is listed under Capabilities.

A free personal Apple ID is sufficient for local use.

## Usage

```
MusicMatch <folder> [flags]
```

Typical run:
```
MusicMatch ~/Music/iPod-Library --verbose
```

Dry run first to see what it would do without touching anything:
```
MusicMatch ~/Music/iPod-Library --dry-run --verbose
```

### Flags

| Flag | Behavior |
|---|---|
| `--reprocess`        | Re-process every file, ignoring the "already processed" marker. |
| `--retry-failed`     | Only retry files previously marked as no-match. |
| `--force`            | Overwrite existing `album` / `year` / `track` / `genre` / `artist` / `title` tags. |
| `--force-art`        | Overwrite existing cover art. |
| `--dry-run`          | Identify + resolve, but don't write files or set markers. |
| `--verbose`, `-v`    | Per-file details (matched title, resolved album, artwork size). |
| `--formats=mp3,m4a`  | Restrict the scan to specific extensions (default: all supported). |
| `-h`, `--help`       | Print usage. |

## How it works

1. **Scan** the target folder recursively. Skip symlinks and hidden files.
2. **Check the xattr** `com.musicmatch.processed` on each file. If present and matched, skip (unless `--reprocess`).
3. **Read existing tags** via AVFoundation. If album + artwork are already present, mark as processed and move on.
4. **Generate a Shazam signature** by reading up to ~20 seconds of PCM into `SHSignatureGenerator`.
5. **Match** against the public Shazam catalog via `SHSession`.
6. **Resolve the album** via the iTunes Search API (`lookup?id=` when Shazam returned an Apple Music ID, otherwise a `search?term=artist+title` fallback). Throttled to ~4 req/s.
7. **Download 600×600 artwork** from the iTunes artwork CDN (only if the file doesn't already have artwork, unless `--force-art`).
8. **Write tags** to a temp file, then atomically replace the original:
   - `.m4a` / `.mp4`: `AVAssetExportSession` with passthrough preset.
   - `.mp3` / `.aac` / `.aiff` / `.wav`: `ffmpeg -c copy` with `-metadata`.
9. **Set the processed xattr** with `{ v, date, matched, source }` so the file is skipped on the next run.

### Verifying tags

```
ffprobe song.mp3
mdls song.m4a | grep -E 'kMDItemAlbum|kMDItemAlbumArtist'
xattr -p com.musicmatch.processed song.mp3   # JSON marker
```

## Architecture

| File | Responsibility |
|---|---|
| `main.swift`          | Arg parsing, orchestration loop, summary. |
| `Scanner.swift`       | Recursive folder walk + extension filter. |
| `AudioFile.swift`     | Format enum + existing-tag reader via `AVAsset`. |
| `Shazam.swift`        | `SHSession` actor + signature generation. |
| `ITunesLookup.swift`  | iTunes Search API client + artwork fetcher + rate limiter. |
| `TagWriter.swift`     | `MP4TagWriter` (AVFoundation) and `MP3TagWriter` (ffmpeg). |
| `FFmpeg.swift`        | `ffmpeg` locator + process runner. |
| `ProcessedMarker.swift` | `xattr` read / write wrapper. |
| `Logger.swift`        | Colorized progress output. |
| `Errors.swift`        | Typed error enum. |

## Limitations

- **Match quality** depends on Shazam's catalog. Live recordings, obscure tracks, podcasts, and short clips often won't match; they're stamped `matched:false` and skipped next time (use `--retry-failed` to try again).
- **iTunes rate limits** are unofficial (~20 req/min). Very large libraries may take proportionally long; the tool self-throttles to ~4 req/s.
- **AIFF / WAV** tags are lightly supported — these formats don't carry rich metadata as natively as MP3/M4A.
- **The xattr marker** is a macOS-specific extended attribute. Copying files through tools that strip xattrs (some cloud syncs, FAT32 thumb drives) will cause re-processing on the next run. That's fine — it'll just no-op on files that are already tagged.

## License

MIT. See [`LICENSE`](./LICENSE).

## Contributing

Issues and PRs welcome. This is a small personal tool, not a shipped product — expect rough edges and be kind.
