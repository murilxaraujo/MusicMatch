import Foundation

enum LogLevel {
    case info, success, warn, error, detail
}

struct Logger {
    var verbose: Bool
    var useColor: Bool

    init(verbose: Bool) {
        self.verbose = verbose
        self.useColor = isatty(fileno(stdout)) != 0
    }

    func info(_ message: String)    { emit(message, level: .info) }
    func success(_ message: String) { emit(message, level: .success) }
    func warn(_ message: String)    { emit(message, level: .warn) }
    func error(_ message: String)   { emit(message, level: .error, toStderr: true) }
    func detail(_ message: String)  { if verbose { emit(message, level: .detail) } }

    private func emit(_ message: String, level: LogLevel, toStderr: Bool = false) {
        let prefix: String
        let colorOn: String
        let colorOff = useColor ? "\u{001B}[0m" : ""
        switch level {
        case .info:    prefix = "•";  colorOn = useColor ? "\u{001B}[34m" : ""
        case .success: prefix = "✓";  colorOn = useColor ? "\u{001B}[32m" : ""
        case .warn:    prefix = "!";  colorOn = useColor ? "\u{001B}[33m" : ""
        case .error:   prefix = "✗";  colorOn = useColor ? "\u{001B}[31m" : ""
        case .detail:  prefix = "  ·"; colorOn = useColor ? "\u{001B}[90m" : ""
        }
        let line = "\(colorOn)\(prefix)\(colorOff) \(message)\n"
        if toStderr {
            FileHandle.standardError.write(Data(line.utf8))
        } else {
            FileHandle.standardOutput.write(Data(line.utf8))
        }
    }

    func progress(index: Int, total: Int, message: String) {
        let pad = String(total).count
        let i = String(index).leftPadded(to: pad)
        let colorOn = useColor ? "\u{001B}[90m" : ""
        let colorOff = useColor ? "\u{001B}[0m" : ""
        let line = "\(colorOn)[\(i)/\(total)]\(colorOff) \(message)\n"
        FileHandle.standardOutput.write(Data(line.utf8))
    }
}

private extension String {
    func leftPadded(to width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
