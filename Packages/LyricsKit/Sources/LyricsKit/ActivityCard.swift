import Foundation

/// What the Live Activity shows.
public enum ActivityCard: Equatable, Sendable {
    /// The song and its line.
    case song
    /// "Waiting for Spotify". iOS lets the app start an activity only while it is in front or
    /// from an action the user ran, never later when the music starts, so one goes up before
    /// the music and shows the song when it comes.
    case waiting
    /// No answer from Spotify yet: leave what is on screen.
    case keep
}

extension LyricsEngine {
    /// A song named longer ago than this does not open a new activity: after a sleep it can be
    /// hours old, and the next answer is about a second away.
    static let songIsCurrentFor: TimeInterval = 60

    /// The card for the activity on screen, or for a new one (never `.keep`: a request cannot
    /// wait for Spotify, which may not answer in a garage without signal).
    public func activityCard(isShowing: Bool, at now: Date = Date()) -> ActivityCard {
        if isShowing {
            if track != nil { return .song }
            return status == .nothingPlaying ? .waiting : .keep
        }
        let isCurrent = answeredAt.map { now.timeIntervalSince($0) < Self.songIsCurrentFor } ?? false
        return track != nil && isCurrent ? .song : .waiting
    }

    public func forgetOldSong(at now: Date = Date()) {}
}
