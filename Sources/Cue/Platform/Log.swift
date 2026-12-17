import Foundation
import os

/// Where Cue keeps its files: ~/Library/Application Support/Cue and ~/Library/Logs/Cue.
enum Paths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Cue", isDirectory: true)
    }

    static var settings: URL { support.appendingPathComponent("settings.json") }

    static var logs: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/Cue", isDirectory: true)
    }
}

/// A small log: the unified log for Console.app, plus a text file a user can send along with a bug report.
enum Log {
    private static let logger = Logger(subsystem: "app.cueprompter.Cue", category: "app")
    private static let queue = DispatchQueue(label: "cue.log")
    private static let file = Paths.logs.appendingPathComponent("cue.log")
    private static let maxBytes = 1_000_000

    static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
        write("INFO  " + message)
    }

    static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        write("ERROR " + message)
    }

    private static func write(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size > maxBytes {
                let old = file.deletingPathExtension().appendingPathExtension("old.log")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: file, to: old)
            }
            let data = Data("\(stamp) \(line)\n".utf8)
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: file)
            }
        }
    }
}
