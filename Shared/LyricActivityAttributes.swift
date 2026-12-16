import ActivityKit
import Foundation
import LyricsKit

/// One Live Activity per listening session. The track lives in the content state,
/// so a track change updates the activity instead of ending and restarting it.
struct LyricActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var trackName: String
        var artist: String
        var currentLine: String
        var nextLine: String?
        var lineNumber: Int
        var lineCount: Int
        var isPlaying: Bool
        /// Wall-clock start and end of the track, so `ProgressView(timerInterval:)`
        /// animates the progress bar without further updates.
        var trackStart: Date
        var trackEnd: Date
        var pausedFraction: Double
        /// Optional so activities started by an older build (no style field) still decode.
        var themeRaw: String?
        /// The lines after `currentLine` with the moment each starts (`SungLines`). Optional like the
        /// style; nil while nothing moves.
        var linesAhead: [CardLines.Line]?

        var theme: LyricTheme { themeRaw.flatMap(LyricTheme.init(rawValue:)) ?? .midnight }
    }

    var sessionStarted: Date
}

extension LyricActivityAttributes.ContentState {
    /// On screen before the music, because iOS does not let the app start an activity later,
    /// when the song does.
    static func waiting(theme: LyricTheme) -> LyricActivityAttributes.ContentState {
        let now = Date()
        return LyricActivityAttributes.ContentState(
            trackName: "Lyricar",
            artist: "Spotify",
            currentLine: "Waiting for Spotify",
            nextLine: "Play a song to see its lyrics",
            lineNumber: 0,
            lineCount: 0,
            isPlaying: false,
            trackStart: now,
            trackEnd: now,
            pausedFraction: 0,
            themeRaw: theme.rawValue
        )
    }

    static let preview = LyricActivityAttributes.ContentState(
        trackName: "Open Road",
        artist: "Lyricar",
        currentLine: "Every mile a line I know",
        nextLine: "Radio low, the city sleeps",
        lineNumber: 2,
        lineCount: 31,
        isPlaying: true,
        trackStart: .now.addingTimeInterval(-40),
        trackEnd: .now.addingTimeInterval(203),
        pausedFraction: 0.16,
        themeRaw: LyricTheme.motorsport.rawValue
    )
}
