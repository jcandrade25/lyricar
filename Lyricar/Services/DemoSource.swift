#if DEBUG
import Foundation
import LyricsKit

/// Debug-only stand-in for Spotify, enabled with the `-LyricarDemo` launch argument.
/// It fakes only the playback clock; lyrics still come from LRCLIB through the real
/// engine, so every surface renders real data. Used for screenshots when nothing
/// is playing on the account.
///
/// `-LyricarDemoSong` plays `DemoSong` instead, an invented song whose lyrics were
/// written for this project and are served offline, for media that gets published.
/// `-LyricarDemoStart <seconds>` sets where the fake track starts, and
/// `-LyricarDemoSilence <seconds>` how long nothing plays before it does.
final class DemoSource: NowPlayingSource, UpNextSource, PlayerControlling, @unchecked Sendable {
    /// Wall-clock moment the fake track was at 0 ms; commands move it like Spotify would.
    private var started: Date
    private var pausedAt: Int?
    private let silentUntil: Date
    let track = DemoSource.playsSong ? DemoSong.track : SpotifyTrack(
        id: "demo-midnight-city",
        name: "Midnight City",
        artists: ["M83"],
        album: "Midnight City",
        artworkURL: nil,
        durationMs: 241_000
    )

    init() {
        func seconds(_ key: String) -> Double? { UserDefaults.standard.string(forKey: key).flatMap(Double.init) }
        silentUntil = Date().addingTimeInterval(seconds("LyricarDemoSilence") ?? 0)
        started = silentUntil.addingTimeInterval(-(seconds("LyricarDemoStart") ?? 34))
    }

    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-LyricarDemo") }
    /// Only together with `-LyricarDemo`: alone it would hand a real Spotify session a lyrics
    /// client that answers every real track with a definitive miss.
    static var playsSong: Bool { isRequested && ProcessInfo.processInfo.arguments.contains("-LyricarDemoSong") }

    func currentlyPlaying() async throws -> NowPlaying? {
        let now = Date()
        guard now >= silentUntil else { return nil }
        let progress = pausedAt ?? Int(now.timeIntervalSince(started) * 1000) % track.durationMs
        let sample = PlaybackSample(trackID: track.id, progressMs: progress, durationMs: track.durationMs,
                                    isPlaying: pausedAt == nil, sampledAt: now)
        return NowPlaying(track: track, sample: sample, rttMs: 0)
    }

    /// The fake track plays over and over.
    func upNext() async throws -> [SpotifyTrack] { [track, track, track] }

    func send(_ command: PlayerCommand) async throws {
        NSLog("LYRICAR-DEMO received %@", String(describing: command))
        let now = Date()
        let position = pausedAt ?? Int(now.timeIntervalSince(started) * 1000) % track.durationMs
        switch command {
        case .seek(let ms):
            if pausedAt != nil { pausedAt = ms } else { started = now.addingTimeInterval(-Double(ms) / 1000) }
        case .pause:
            pausedAt = position
        case .play:
            if let paused = pausedAt { started = now.addingTimeInterval(-Double(paused) / 1000) }
            pausedAt = nil
        case .next, .previous:
            started = now
            pausedAt = nil
        }
    }
}
#endif
