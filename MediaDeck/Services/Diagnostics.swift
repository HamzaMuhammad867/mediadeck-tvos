import Foundation
import os

/// In-app diagnostic log (viewable in Settings → Diagnostics) plus unclean-exit detection.
final class Diagnostics: @unchecked Sendable {
    enum Level: String { case info = "INFO", warning = "WARN", error = "ERROR" }

    static let shared = Diagnostics()

    private let logger = Logger(subsystem: "com.optesol.mediadeck", category: "app")
    private let queue = DispatchQueue(label: "com.optesol.mediadeck.diagnostics")
    private var lines: [String] = []
    private var pendingWrites = 0
    private let maxLines = 400
    private let fileURL: URL

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        fileURL = caches.appendingPathComponent("mediadeck-log.txt")
        if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
            lines = text.split(separator: "\n").suffix(maxLines).map(String.init)
        }
    }

    static func log(_ message: String, level: Level = .info) {
        shared.write(message, level: level)
    }

    func write(_ message: String, level: Level) {
        switch level {
        case .info: logger.info("\(message, privacy: .public)")
        case .warning: logger.warning("\(message, privacy: .public)")
        case .error: logger.error("\(message, privacy: .public)")
        }
        let line = "\(Self.formatter.string(from: Date())) [\(level.rawValue)] \(message)"
        queue.async {
            self.lines.append(line)
            if self.lines.count > self.maxLines {
                self.lines.removeFirst(self.lines.count - self.maxLines)
            }
            self.pendingWrites += 1
            if self.pendingWrites >= 15 || level != .info { self.persistLocked() }
        }
    }

    func snapshot() -> [String] { queue.sync { lines } }

    func flush() { queue.sync { persistLocked() } }

    func clear() {
        queue.sync {
            lines.removeAll()
            persistLocked()
        }
    }

    private func persistLocked() {
        pendingWrites = 0
        try? lines.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
    }

    // MARK: Unclean-exit detection

    private static let runningKey = "mediadeck.session.running"

    /// Call once at launch. Returns true if the previous run ended while the app was in the foreground
    /// (crash, watchdog kill or forced quit during use).
    static func beginSession() -> Bool {
        let unclean = UserDefaults.standard.bool(forKey: runningKey)
        UserDefaults.standard.set(true, forKey: runningKey)
        NSSetUncaughtExceptionHandler { exception in
            Diagnostics.shared.write("Uncaught exception: \(exception.name.rawValue) – \(exception.reason ?? "no reason")",
                                     level: .error)
            Diagnostics.shared.flush()
        }
        return unclean
    }

    static func markForeground() { UserDefaults.standard.set(true, forKey: runningKey) }

    static func markBackground() {
        UserDefaults.standard.set(false, forKey: runningKey)
        shared.flush()
    }
}
