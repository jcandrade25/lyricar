import Foundation

/// The lines one update of the Live Activity carries: the one being sung and the next ones, each
/// with the moment it starts. The card shows each at its moment by itself (`SungLines` in the app).
///
/// iOS publishes 240 updates an hour for an activity, then one every 15 seconds. An update per line
/// spends that in about twenty minutes, and from then on a line or a skipped song shows late.
public struct CardLines: Equatable, Sendable {
    public struct Line: Codable, Hashable, Sendable {
        public var text: String
        public var startsAt: Date

        public init(text: String, startsAt: Date) {
            self.text = text
            self.startsAt = startsAt
        }
    }

    /// The line being sung, -1 before the first one.
    public var index: Int
    /// The lines after it.
    public var ahead: [Line]
    /// When the first line left out starts. Nil when the card has the rest of the song.
    public var runsOutAt: Date?

    /// About a minute of a song. Every line makes the card slower to draw, and iOS ends a drawing that
    /// takes ten seconds: on GitHub's Mac, some five times slower than an iPhone, most with 16 never came up.
    public static let limit = 12
    /// With fewer lines than this left the card needs the next ones: one update may come 15 s late.
    static let refillBelow = 4
    /// What iOS lets an activity hold is 4 KB, everything included.
    static let maxTextBytes = 1600
    /// Lines that moved less than this stay where they are.
    static let tolerance: TimeInterval = 0.3

    init(index: Int, ahead: [Line] = [], runsOutAt: Date? = nil) {
        self.index = index
        self.ahead = ahead
        self.runsOutAt = runsOutAt
    }

    /// What fits of `lines` after `index`, up to the end of the song.
    init(after index: Int, in lines: [LyricLine], musicStart: Date, songMs: Int, limit: Int = CardLines.limit) {
        self.init(index: index)
        var bytes = 0
        for line in lines.dropFirst(index + 1) where line.startMs < songMs {
            let next = Line(text: line.displayText, startsAt: musicStart.addingTimeInterval(Double(line.startMs) / 1000))
            bytes += next.text.utf8.count
            guard ahead.count < limit, bytes <= Self.maxTextBytes else {
                runsOutAt = next.startsAt
                return
            }
            ahead.append(next)
        }
    }

    /// Whether a card with these lines needs an update to go on with `now`, the lines as the engine
    /// has them at this moment: it lacks the one being sung, shows them at the wrong time or is
    /// about to run out.
    public func needsUpdate(for now: CardLines) -> Bool {
        let sung = now.index - index
        guard sung >= 0, sung <= ahead.count else { return true }
        let left = ahead.dropFirst(sung)
        if zip(left, now.ahead).contains(where: { abs($0.startsAt.timeIntervalSince($1.startsAt)) > Self.tolerance }) { return true }
        return left.count < Self.refillBelow && now.ahead.count > left.count
    }
}

/// The updates one activity got in the last hour, of the 240 that iOS publishes.
public struct CardBudget: Sendable {
    private var updates: [Date] = []

    public init() {}

    public var spent: Int { updates.count }

    public mutating func spend(at now: Date) {
        updates.removeAll { now.timeIntervalSince($0) > 3600 }
        updates.append(now)
    }

    /// Half of them are gone: a drive that starts now could use up the rest.
    public func isRunningLow(at now: Date) -> Bool { count(at: now) > 120 }

    /// From here on a line gets an update only after a rest (`hasRested`), so that iOS does not stop at
    /// the limit with a skipped song or a pause still to show.
    public func isNearlySpent(at now: Date) -> Bool { count(at: now) > 200 }

    /// Whether iOS would publish another one now, even past the limit.
    public func hasRested(at now: Date) -> Bool { updates.last.map { now.timeIntervalSince($0) >= 15 } ?? true }

    private func count(at now: Date) -> Int { updates.count { now.timeIntervalSince($0) <= 3600 } }
}

extension LyricsEngine {
    /// The lines for an update of the card right now, the next ones up to `limit`. Only while the song
    /// plays and has timed lyrics.
    public func cardLines(ahead limit: Int = CardLines.limit) -> CardLines {
        let index = currentIndex ?? -1
        guard isPlaying, let track, let document, document.syncType == .lineSynced, let start = trackStartDate() else {
            return CardLines(index: index)
        }
        return CardLines(after: index, in: document.lines, musicStart: start, songMs: track.durationMs, limit: limit)
    }
}
