#if DEBUG
import Foundation
import Testing
@testable import LyricsKit

private let otherSong = SpotifyTrack(id: "other", name: "Some Other Song", artists: ["Someone"], album: "",
                                     artworkURL: nil, durationMs: 200_000)

private func playing(_ track: SpotifyTrack) -> NowPlaying {
    let sample = PlaybackSample(trackID: track.id, progressMs: 10_000, durationMs: track.durationMs, isPlaying: true, sampledAt: Date())
    return NowPlaying(track: track, sample: sample, rttMs: 20, deviceType: "Smartphone")
}

/// Offline: knows the demo song and answers "no lyrics" for any other track.
@MainActor private func makeEngine() -> LyricsEngine {
    LyricsEngine(lyricsSource: DemoSong.client(), offsets: UserDefaults(suiteName: "lyricar.tests.\(UUID())")!)
}

/// What the Live Activity shows before, during and after the music. iOS lets an app start one
/// only while it is in front or from an action the user ran, never later when the music starts.
/// On 13 Dec 2026 Lyricar was opened in the car before the music, started none, and the whole
/// drive had no lyrics on the dashboard.
@MainActor @Suite struct ActivityCardTests {
    @Test func beforeTheMusicItStartsWaiting() {
        let engine = makeEngine()
        engine.apply(nil)
        #expect(engine.activityCard(isShowing: false) == .waiting)
    }

    /// The first poll can fail in a garage without signal, and the request cannot wait for it.
    @Test func withoutAnAnswerFromSpotifyItStillStarts() {
        #expect(makeEngine().activityCard(isShowing: false) == .waiting)
    }

    @Test func theSongReplacesTheWaitingCard() {
        let engine = makeEngine()
        engine.apply(nil)
        engine.apply(playing(otherSong))
        #expect(engine.activityCard(isShowing: true) == .song)
        #expect(engine.activityCard(isShowing: false) == .song)
    }

    @Test func whenNothingPlaysAnymoreItWaitsAgain() {
        let engine = makeEngine()
        engine.apply(playing(otherSong))
        engine.apply(nil)
        #expect(engine.activityCard(isShowing: true) == .waiting)
    }

    /// A relaunch takes over the activity of the last process and knows nothing for a moment.
    @Test func aCardOnScreenKeepsItsLineUntilSpotifyAnswers() {
        #expect(makeEngine().activityCard(isShowing: true) == .keep)
    }

    /// After a sleep the engine's song can be hours old: a new card must not open with its line.
    /// One already on screen keeps the song through a tunnel.
    @Test func aSongFromAnHourAgoDoesNotOpenANewCard() {
        let engine = makeEngine()
        engine.apply(playing(otherSong))
        let anHourLater = Date().addingTimeInterval(3600)
        #expect(engine.activityCard(isShowing: false, at: anHourLater) == .waiting)
        #expect(engine.activityCard(isShowing: true, at: anHourLater) == .song)
    }

    /// The Show Lyrics action after a sleep: the card it opened is on screen now, and the old
    /// song must not reach it before Spotify answers, which takes long without signal.
    @Test func anOldSongIsForgottenUntilSpotifyAnswers() {
        let engine = makeEngine()
        engine.apply(playing(otherSong))
        engine.forgetOldSong(at: Date().addingTimeInterval(3600))
        #expect(engine.track == nil)
        #expect(!engine.isPlaying)
        #expect(engine.activityCard(isShowing: true) == .keep)
        engine.apply(playing(otherSong))
        #expect(engine.activityCard(isShowing: true) == .song)
    }

    @Test func theSongOfThisMinuteIsNotForgotten() {
        let engine = makeEngine()
        engine.apply(playing(otherSong))
        engine.forgetOldSong(at: Date().addingTimeInterval(30))
        #expect(engine.track == otherSong)
        #expect(engine.activityCard(isShowing: true) == .song)
    }
}

/// The Live Activity redraws when the song or its lyrics change and reads the status right then.
/// With the status set afterwards it kept the last line of a song that was over, and "Finding
/// lyrics" for the whole of a song that has none.
@MainActor @Suite struct StatusBeforeChangeTests {
    /// The status each kind of change was announced with, in order.
    final class Heard {
        var statuses: [(change: LyricsEngine.Change, status: LyricsEngine.Status)] = []
        func last(_ change: LyricsEngine.Change) -> LyricsEngine.Status? { statuses.last { $0.change == change }?.status }
    }

    func listen(to engine: LyricsEngine) -> Heard {
        let heard = Heard()
        engine.observe { [weak engine] change in
            guard let engine else { return }
            heard.statuses.append((change, engine.status))
        }
        return heard
    }

    @Test func theEndOfTheMusicIsAnnouncedAsNothingPlaying() {
        let engine = makeEngine()
        engine.apply(playing(otherSong))
        let heard = listen(to: engine)
        engine.apply(nil)
        #expect(heard.last(.track) == .nothingPlaying)
    }

    @Test func aNewSongIsAnnouncedAsFindingLyrics() {
        let engine = makeEngine()
        engine.apply(nil)
        let heard = listen(to: engine)
        engine.apply(playing(otherSong))
        #expect(heard.last(.track) == .loadingLyrics)
    }

    @Test func aSongWithoutLyricsIsAnnouncedAsSuch() async throws {
        let engine = makeEngine()
        let heard = listen(to: engine)
        engine.apply(playing(otherSong))
        try await waitUntil { heard.last(.lyrics) != nil }
        #expect(heard.last(.lyrics) == .noLyrics)
    }

    @Test func foundLyricsAreAnnouncedAsReady() async throws {
        let engine = makeEngine()
        let heard = listen(to: engine)
        engine.apply(playing(DemoSong.track))
        try await waitUntil { heard.last(.lyrics) != nil }
        #expect(heard.last(.lyrics) == .ready)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition(), "timed out")
    }
}
#endif
