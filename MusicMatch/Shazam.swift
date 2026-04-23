import Foundation
import AVFoundation
import ShazamKit

struct ShazamResult {
    var title: String?
    var artist: String?
    var artworkURL: URL?
    var appleMusicID: String?
    var genres: [String]
    var isrc: String?
}

actor ShazamMatcher {
    private let session = SHSession()
    private let maxSeconds: Double

    init(maxSeconds: Double = 20) {
        self.maxSeconds = maxSeconds
    }

    func match(file url: URL) async throws -> ShazamResult? {
        let signature: SHSignature
        do {
            signature = try generateSignature(from: url)
        } catch {
            throw MusicMatchError.shazamSignatureFailed(error)
        }

        let outcome = await session.result(from: signature)
        switch outcome {
        case .match(let match):
            guard let item = match.mediaItems.first else { return nil }
            return ShazamResult(
                title: item.title,
                artist: item.artist,
                artworkURL: item.artworkURL,
                appleMusicID: item.appleMusicID,
                genres: item.genres,
                isrc: item.isrc
            )
        case .noMatch:
            return nil
        case .error(let error, _):
            throw MusicMatchError.shazamSessionError(error)
        }
    }

    private func generateSignature(from url: URL) throws -> SHSignature {
        let audioFile = try AVAudioFile(forReading: url)
        let generator = SHSignatureGenerator()
        let sampleRate = audioFile.processingFormat.sampleRate
        let maxFrames = AVAudioFramePosition(sampleRate * maxSeconds)
        let chunkCapacity: AVAudioFrameCount = 8192

        guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFile.processingFormat,
                                            frameCapacity: chunkCapacity) else {
            throw NSError(domain: "MusicMatch.Shazam", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Could not allocate PCM buffer"])
        }

        var framesFed: AVAudioFramePosition = 0
        while framesFed < maxFrames {
            try audioFile.read(into: buffer, frameCount: chunkCapacity)
            if buffer.frameLength == 0 { break }
            try generator.append(buffer, at: nil)
            framesFed += AVAudioFramePosition(buffer.frameLength)
            if buffer.frameLength < chunkCapacity { break }
        }
        return generator.signature()
    }
}
