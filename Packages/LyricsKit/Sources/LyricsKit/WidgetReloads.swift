import Foundation

/// When to ask iOS to refresh the widgets.
///
/// With the app in the background iOS runs a few refreshes an hour and drops what is asked for while
/// one waits. A timeline already follows its song and runs into the next ones
/// (`LyricsSnapshot.schedule`), so the app asks only when that is wrong or falls short, and once,
/// when the snapshot has everything. Asking for a new song before its lyrics were in left one
/// without them for three and a half minutes on 13 Dec 2026: iOS ran that refresh and held the next.
///
/// Pure and given the time by the caller, so the rules are unit tested here; `WidgetBridge` applies
/// them.
public struct WidgetReloads: Sendable {
    /// How long a new song waits for its lyrics before the widgets show its title alone.
    static let lyricsWait: TimeInterval = 3
    /// Changes that only make the widgets better share one refresh this often.
    static let spacing: TimeInterval = 30

    private struct Wait: Sendable {
        var song: LyricsSnapshot
        var until: Date
    }

    private var given: LyricsSnapshot?
    private var askedAt = Date.distantPast
    private var wait: Wait?

    public init() {}

    /// The app asked iOS for a refresh that shows `snapshot`.
    public mutating func asked(for snapshot: LyricsSnapshot, at now: Date) {
        given = snapshot
        askedAt = now
        wait = nil
    }

    /// When to ask for a refresh that shows `snapshot`, or nil when the widgets already do. The
    /// answer replaces the one before.
    public mutating func plan(_ snapshot: LyricsSnapshot, findingLyrics: Bool, at now: Date) -> Date? {
        switch need(for: snapshot, at: now) {
        case .nothing:
            return nil
        case .soon:
            return max(now, askedAt.addingTimeInterval(Self.spacing))
        case .now:
            guard findingLyrics else { return now }
            if wait?.song.isSameSong(as: snapshot) != true {
                wait = Wait(song: snapshot, until: now.addingTimeInterval(Self.lyricsWait))
            }
            return max(now, wait?.until ?? now)
        }
    }

    private enum Need { case nothing, soon, now }

    private func need(for new: LyricsSnapshot, at now: Date) -> Need {
        guard let expected = given?.songs(from: now), let shown = expected.first else { return .now }
        guard shown.isSameSong(as: new), shown.document == new.document, shown.isPlaying == new.isPlaying else { return .now }
        let movedBy = new.isPlaying
            ? abs(new.trackStartDate.timeIntervalSince(shown.trackStartDate))
            : abs(Double(new.pausedPositionMs - shown.pausedPositionMs)) / 1000
        if movedBy >= 1 { return .now }
        let knowsWhatFollows = expected.dropFirst().elementsEqual(new.upNext ?? []) {
            $0.isSameSong(as: $1) && $0.document == $1.document
        }
        return movedBy >= 0.3 || !knowsWhatFollows ? .soon : .nothing
    }
}

private extension LyricsSnapshot {
    func isSameSong(as other: LyricsSnapshot) -> Bool { trackName == other.trackName && artist == other.artist }
}
