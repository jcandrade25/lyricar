import Foundation

/// What the Live Activity shows.
public enum ActivityCard: Equatable, Sendable {
    /// The song and its line.
    case song
    /// Nothing plays yet.
    case waiting
    /// Nothing new: leave what is on screen.
    case keep
}

extension LyricsEngine {
    public func activityCard(isShowing: Bool, at now: Date = Date()) -> ActivityCard { .keep }
}
