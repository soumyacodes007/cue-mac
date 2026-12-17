import Foundation

/// Speaking pace from how far the reader got over the last half minute, and the time left at that pace.
public final class PaceMeter {
    private var samples: [(at: TimeInterval, words: Int)] = []
    private let clock: () -> TimeInterval

    /// The span pace is measured over, in seconds.
    public var window: TimeInterval = 30
    /// Assumed pace before there is enough to measure; a typical presenter speaks about 140 wpm.
    public var defaultWordsPerMinute: Double = 140

    public init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    /// Records that `wordsSpoken` words of the script have been said in total.
    public func record(_ wordsSpoken: Int) {
        let now = clock()
        samples.append((now, wordsSpoken))
        while samples.count > 2, let first = samples.first, now - first.at > window { samples.removeFirst() }
    }

    /// Forget everything, e.g. after a jump or a pause, so the gap is not counted as slow speech.
    public func reset() { samples.removeAll() }

    /// Measured words per minute, or nil until at least 5 seconds and 5 words have been seen.
    public var wordsPerMinute: Double? {
        guard samples.count >= 2, let first = samples.first, let last = samples.last else { return nil }
        let minutes = (last.at - first.at) / 60
        let words = last.words - first.words
        if minutes < 5.0 / 60 || words < 5 { return nil }
        return Double(words) / minutes
    }

    /// Seconds left at the measured (or default) pace.
    public func timeLeft(wordsLeft: Int) -> TimeInterval {
        let wpm = wordsPerMinute ?? defaultWordsPerMinute
        return Double(wordsLeft) / max(wpm, 40) * 60
    }

    /// "2:05" or "1:02:05".
    public static func format(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0).rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
