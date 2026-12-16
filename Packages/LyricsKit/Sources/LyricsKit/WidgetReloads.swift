import Foundation

/// When to ask iOS to refresh the widgets.
///
/// With the app in the background iOS rations refreshes: on a Home Screen a few an hour, in CarPlay
/// one every five minutes for a widget on screen. One asked for too early waits for its turn, and
/// what is asked for meanwhile is dropped. So a refresh the widgets can do without makes the next
/// one late, and that may be the one for a skipped song. A timeline already follows its song and
/// runs into the next ones (`LyricsSnapshot.schedule`): the app asks only when that is wrong or
/// about to run out, and once, when the snapshot has everything. Asking for a new song before its
/// lyrics were in left one without them for three and a half minutes on 13 Dec 2026: iOS ran that
/// refresh and held the next.
///
/// Pure and given the time by the caller, so the rules are unit tested here; `WidgetBridge` applies
/// them.
public struct WidgetReloads: Sendable {
    /// How long a change waits for lyrics and songs the app is still looking up.
    static let patience: TimeInterval = 3
    /// How long a pause waits: after Siri the music goes on, and that needs a refresh of its own.
    static let pauseWait: TimeInterval = 10
    /// With fewer songs ahead than this the widgets need more of them.
    static let enoughAhead = 2
    /// Lyrics off by less than this can wait for the next refresh. The clock corrected itself by
    /// 0.3 s or more in one song of every three that an iPhone played on the road.
    static let tolerance: TimeInterval = 1
    /// Changes the widgets need later share one refresh this often.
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

    /// When to ask for a refresh that shows `snapshot`, or nil when the widgets can do without. The
    /// answer replaces the one before. `isGathering`: the app is still looking up what belongs in it.
    /// `isInCar`: a pause asks for nothing, or the refresh for the music going on finds no turn.
    public mutating func plan(_ snapshot: LyricsSnapshot, isGathering: Bool, isInCar: Bool = false, at now: Date) -> Date? {
        switch need(for: snapshot, at: now) {
        case .nothing:
            wait = nil
            return nil
        case .later:
            wait = nil
            return max(now, askedAt.addingTimeInterval(Self.spacing))
        case .pause:
            return isInCar ? nil : due(snapshot, after: Self.pauseWait, at: now)
        case .now:
            return isGathering ? due(snapshot, after: Self.patience, at: now) : now
        }
    }

    /// Counted from the first time the app came with this song, whatever else happens meanwhile.
    private mutating func due(_ snapshot: LyricsSnapshot, after seconds: TimeInterval, at now: Date) -> Date {
        if let wait, wait.song.isSameSong(as: snapshot), wait.song.isPlaying == snapshot.isPlaying { return max(now, wait.until) }
        let until = now.addingTimeInterval(seconds)
        wait = Wait(song: snapshot, until: until)
        return until
    }

    private enum Need { case nothing, later, now, pause }

    private func need(for new: LyricsSnapshot, at now: Date) -> Need {
        // From a moment ago: the app may see a song end just before or after the widgets do.
        let shown = given?.songs(from: now.addingTimeInterval(-Self.tolerance)) ?? []
        guard let place = shown.firstIndex(where: { $0.shows(new) }) else {
            return shown.first?.isPlaying == true && !new.isPlaying ? .pause : .now
        }
        let ahead = shown[(place + 1)...]
        let next = new.upNext ?? []
        let isRight = ahead.count <= next.count && zip(ahead, next).allSatisfy { $0.isSameSong(as: $1) && $0.document == $1.document }
        return !isRight || ahead.count < min(Self.enoughAhead, next.count) ? .later : .nothing
    }
}

private extension LyricsSnapshot {
    func isSameSong(as other: LyricsSnapshot) -> Bool { trackName == other.trackName && artist == other.artist }

    /// Whether widgets with this song already show what `new` says.
    func shows(_ new: LyricsSnapshot) -> Bool {
        guard isSameSong(as: new), document == new.document, isPlaying == new.isPlaying else { return false }
        let distance = isPlaying
            ? abs(new.trackStartDate.timeIntervalSince(trackStartDate))
            : abs(Double(new.pausedPositionMs - pausedPositionMs)) / 1000
        return distance < WidgetReloads.tolerance
    }
}
