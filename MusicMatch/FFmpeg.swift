import Foundation

enum FFmpeg {
    static func locate() -> String? {
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        // Fall back to PATH lookup via /usr/bin/env.
        let probe = Process()
        probe.launchPath = "/usr/bin/env"
        probe.arguments = ["which", "ffmpeg"]
        let pipe = Pipe()
        probe.standardOutput = pipe
        probe.standardError = Pipe()
        do {
            try probe.run()
            probe.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if probe.terminationStatus == 0, !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        } catch {
            return nil
        }
        return nil
    }

    @discardableResult
    static func run(_ executable: String, args: [String]) throws -> (stdout: String, stderr: String) {
        let proc = Process()
        proc.launchPath = executable
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let out = String(data: outData, encoding: .utf8) ?? ""
        let err = String(data: errData, encoding: .utf8) ?? ""
        if proc.terminationStatus != 0 {
            throw MusicMatchError.ffmpegFailed(exitCode: proc.terminationStatus, stderr: err.isEmpty ? out : err)
        }
        return (out, err)
    }
}
