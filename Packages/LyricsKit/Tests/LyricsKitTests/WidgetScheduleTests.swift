import Foundation
import Testing
@testable import LyricsKit

private let start = Date(timeIntervalSince1970: 4_000_000)

/// A playing song that starts at `from` seconds, with one line at each of `lines` (seconds into it).
private func song(_ name: String, from offset: TimeInterval, seconds: Int, lines: [Double]?) -> LyricsSnapshot {
    let document = lines.map { starts in
        LyricsDocument(syncType: .lineSynced, lines: starts.enumerated().map { index, at in
            LyricLine(id: index, startMs: Int((at * 1000).rounded()), text: "\(name) \(index)")
        }, provider: "test")
    }
    return LyricsSnapshot(trackName: name, artist: "A", provider: "test", document: document, isPlaying: true,
                          durationMs: seconds * 1000, trackStartDate: start + offset, pausedPositionMs: 0, updatedAt: start)
}

/// "one" for 20 s, "two" for 30 s, "three" for 10 s.
private func playlist() -> LyricsSnapshot {
    var first = song("one", from: 0, seconds: 20, lines: [1, 5, 9])
    first.upNext = [song("two", from: 20, seconds: 30, lines: [2, 10]), song("three", from: 50, seconds: 10, lines: [4])]
    return first
}

private extension LyricsSnapshot.Schedule {
    var songs: [String] { steps.map(\.song.trackName) }
    var seconds: [TimeInterval] { steps.map { $0.date.timeIntervalSince(start) } }
}

/// In the background iOS refreshes a widget when it sees fit. On 13 Dec 2026 it ran 22 of the 270
/// refreshes the app asked for, nine minutes late on average, and every song that started meanwhile
/// kept the lyrics of an earlier one. So a widget's timeline carries the next songs too.
@Suite struct WidgetScheduleTests {
    @Test func runsIntoTheNextSongs() {
        let schedule = playlist().schedule(from: start + 6)
        #expect(schedule.songs == ["one", "one", "two", "two", "two", "three", "three", "three"])
        #expect(schedule.seconds == [6, 9, 20, 22, 30, 50, 54, 60])
        #expect(schedule.steps.map(\.lineIndex) == [1, 2, nil, 0, 1, nil, 0, nil])
        #expect(schedule.refreshAt == start + 62)
    }

    /// The refresh asked for at a song change can run when that song is already over.
    @Test func aLateRefreshStartsInTheSongThatPlaysByThen() {
        let schedule = playlist().schedule(from: start + 33)
        #expect(schedule.songs == ["two", "three", "three", "three"])
        #expect(schedule.seconds == [33, 50, 54, 60])
        #expect(schedule.steps.first?.lineIndex == 1)
    }

    @Test func aSongWithoutLyricsGivesWayToTheNext() {
        var first = song("one", from: 0, seconds: 20, lines: nil)
        first.upNext = [song("two", from: 20, seconds: 30, lines: nil), song("three", from: 50, seconds: 10, lines: [4])]
        let schedule = first.schedule(from: start + 1)
        #expect(schedule.songs == ["one", "two", "three", "three", "three"])
        #expect(schedule.seconds == [1, 20, 50, 54, 60])
    }

    @Test func pausedItStaysOnItsLine() {
        var paused = playlist()
        paused.isPlaying = false
        paused.pausedPositionMs = 5500
        let schedule = paused.schedule(from: start + 25)
        #expect(schedule.songs == ["one"])
        #expect(schedule.steps.first?.lineIndex == 1)
        #expect(schedule.refreshAt == nil)
    }

    /// Spotify closed: the songs of its queue are not coming.
    @Test func whenTheMusicStopsItStaysOnTheLineItReached() {
        let stopped = playlist().paused(at: start + 23)
        let schedule = stopped.schedule(from: start + 55)
        #expect(schedule.songs == ["two"])
        #expect(schedule.steps.first?.lineIndex == 0)
        #expect(schedule.refreshAt == nil)
        #expect(stopped.paused(at: start + 60) == stopped)
        #expect(playlist().paused(at: start + 90) == playlist(), "over long ago: there is no line to stay on")
    }

    /// Nothing is known past the last song: the app has to say what plays.
    @Test func whenEverySongIsOverItWaitsForTheApp() {
        let schedule = playlist().schedule(from: start + 90)
        #expect(schedule.songs == ["three"])
        #expect(schedule.steps.first?.lineIndex == nil, "no line of a song that is over is being sung")
        #expect(schedule.refreshAt == nil)
    }

    @Test func aFullTimelineContinuesFromItsLastStep() {
        let schedule = playlist().schedule(from: start + 6, limit: 4)
        #expect(schedule.seconds == [6, 9, 20, 22])
        #expect(schedule.refreshAt == start + 22)
    }

    /// The sync correction moves a song's lyrics against the music, so the next song's can start
    /// before this one's last line, or after a short gap. WidgetKit wants the dates in order.
    @Test func correctedSongsStayInOrder() {
        var early = song("one", from: 0, seconds: 20, lines: [1, 19.75])
        early.upNext = [song("two", from: 19.5, seconds: 30, lines: [2])]
        #expect(early.schedule(from: start + 2).seconds == [2, 19.5, 21.5, 49.5])

        var late = song("one", from: 0, seconds: 20, lines: [1])
        late.upNext = [song("two", from: 20.5, seconds: 30, lines: [2])]
        let inTheGap = late.schedule(from: start + 20.25)
        #expect(inTheGap.songs == ["one", "two", "two", "two"])
        #expect(inTheGap.seconds == [20.25, 20.5, 22.5, 50.5])
    }

    /// A lyrics file timed for a longer release has lines after the music ends.
    @Test func linesPastTheEndAreLeftOut() {
        let schedule = song("one", from: 0, seconds: 20, lines: [1, 5, 25]).schedule(from: start + 2)
        #expect(schedule.seconds == [2, 5, 20])
        #expect(schedule.steps.last?.lineIndex == nil)
    }

    @Test func aSnapshotSavedByAnOlderBuildStillLoads() throws {
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(playlist())) as? [String: Any]
        var older = try #require(saved)
        #expect(older.removeValue(forKey: "upNext") != nil)
        let snapshot = try JSONDecoder().decode(LyricsSnapshot.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(snapshot.trackName == "one")
        #expect(snapshot.upNext == nil)
    }
}

/// When the app asks iOS to refresh the widgets: at once when what they show is wrong, later when they
/// are about to run out of songs, never when they can do without.
@Suite struct WidgetReloadsTests {
    /// Widgets that were just given the playlist.
    private func given(_ snapshot: LyricsSnapshot = playlist(), at seconds: TimeInterval = 0) -> WidgetReloads {
        var reloads = WidgetReloads()
        reloads.asked(for: snapshot, at: start + seconds)
        return reloads
    }

    @Test func theFirstSongIsAskedForAtOnce() {
        var reloads = WidgetReloads()
        #expect(reloads.plan(playlist(), isGathering: false, at: start) == start)
    }

    @Test func whatTheyAlreadyHaveIsNotAskedForAgain() {
        var reloads = given()
        #expect(reloads.plan(playlist(), isGathering: false, at: start + 8) == nil)
    }

    /// On 13 Dec 2026 a new song was asked for twice, without its lyrics and then with them. iOS ran
    /// the first and held the second: three and a half minutes of a song without lyrics.
    @Test func aNewSongIsAskedForOnceWithItsLyrics() {
        var reloads = given()
        let bare = song("other", from: 7, seconds: 100, lines: nil)
        #expect(reloads.plan(bare, isGathering: true, at: start + 7) == start + 10)
        // Anything else that happens meanwhile does not put it off.
        #expect(reloads.plan(bare, isGathering: true, at: start + 9) == start + 10)
        let found = song("other", from: 7, seconds: 100, lines: [1, 2])
        #expect(reloads.plan(found, isGathering: false, at: start + 9.5) == start + 9.5)
    }

    /// The widget is in "two" by now without any refresh, so only the longer list is left to send.
    @Test func aSongTheyRanIntoByThemselvesIsNotUrgent() {
        var reloads = given()
        var second = playlist().upNext![0]
        second.upNext = [playlist().upNext![1]]
        #expect(reloads.plan(second, isGathering: false, at: start + 21) == nil)
        second.upNext?.append(song("four", from: 60, seconds: 30, lines: [1]))
        #expect(reloads.plan(second, isGathering: false, at: start + 21) == start + 30)
        #expect(reloads.plan(second, isGathering: false, at: start + 40) == start + 40)
    }

    /// In CarPlay iOS runs one refresh every five minutes. One per song, only to add a song to the
    /// end of the list, left a skipped song waiting for minutes.
    @Test func aLongerListWaitsUntilTheyRunOutOfSongs() {
        let names = ["one", "two", "three", "four", "five", "six"]
        let songs = names.enumerated().map { song($1, from: Double($0) * 100, seconds: 100, lines: [1, 50]) }
        /// What the app knows while song `index` plays: it and the three after it.
        func playing(_ index: Int) -> LyricsSnapshot {
            var now = songs[index]
            now.upNext = Array(songs[(index + 1)...].prefix(3))
            return now
        }
        var reloads = given(playing(0))
        #expect(reloads.plan(playing(1), isGathering: false, at: start + 101) == nil, "three and four are left")
        #expect(reloads.plan(playing(2), isGathering: false, at: start + 201) == start + 201, "only four is")
        reloads.asked(for: playing(2), at: start + 201)
        #expect(reloads.plan(playing(3), isGathering: false, at: start + 301) == nil)
        #expect(reloads.plan(playing(4), isGathering: false, at: start + 401) == nil, "six is the last there is")
    }

    @Test func songsThatWillNotComeAreReplaced() {
        var reloads = given()
        var edited = playlist()
        edited.upNext![0] = song("other", from: 20, seconds: 30, lines: [3])
        #expect(reloads.plan(edited, isGathering: false, at: start + 8) == start + 30)
        edited = playlist()
        edited.upNext![1].document = nil
        #expect(reloads.plan(edited, isGathering: false, at: start + 8) == start + 30, "its lyrics changed")
        edited = playlist()
        edited.upNext!.removeLast()
        #expect(reloads.plan(edited, isGathering: false, at: start + 8) == start + 30, "the list got shorter")
    }

    @Test func aSeekIsUrgent() {
        var reloads = given()
        var ahead = playlist()
        ahead.trackStartDate = start - 10
        #expect(reloads.plan(ahead, isGathering: false, at: start + 6) == start + 6)
    }

    private func paused() -> LyricsSnapshot {
        var paused = playlist()
        paused.isPlaying = false
        paused.pausedPositionMs = 6000
        paused.upNext = nil
        return paused
    }

    /// Siri pauses the music for a moment. A refresh for the pause would take the turn of the one
    /// the music needs when it goes on, later in the song than the widgets think.
    @Test func aPauseWaitsForTheMusicToGoOn() {
        let paused = paused()
        var resumed = playlist()
        resumed.trackStartDate = start + 7

        var reloads = given()
        #expect(reloads.plan(paused, isGathering: false, at: start + 6) == start + 16)
        #expect(reloads.plan(resumed, isGathering: false, at: start + 13) == start + 13)

        reloads = given()
        #expect(reloads.plan(paused, isGathering: false, at: start + 6) == start + 16)
        #expect(reloads.plan(paused, isGathering: false, at: start + 16) == start + 16)
        reloads.asked(for: paused, at: start + 16)
        #expect(reloads.plan(paused, isGathering: false, at: start + 17) == nil)
        resumed.trackStartDate = start + 94
        #expect(reloads.plan(resumed, isGathering: false, at: start + 100) == start + 100)
    }

    /// After a call in the car the widget would stay on the line of the pause for up to five minutes.
    @Test func inACarAPauseAsksForNothing() {
        var reloads = given()
        #expect(reloads.plan(paused(), isGathering: false, isInCar: true, at: start + 6) == nil)
        #expect(reloads.plan(paused(), isGathering: false, isInCar: true, at: start + 60) == nil)
        var resumed = playlist()
        resumed.trackStartDate = start + 55
        #expect(reloads.plan(resumed, isGathering: false, isInCar: true, at: start + 61) == start + 61)
        // Out of the car with the music still stopped.
        #expect(reloads.plan(paused(), isGathering: false, at: start + 70) == start + 80)
    }

    /// The clock corrects itself by a few tenths now and then. The next refresh takes that along.
    @Test func smallCorrectionsAskForNothing() {
        var reloads = given()
        var corrected = playlist()
        for distance in [0.4, -0.9] {
            corrected.trackStartDate = start + distance
            #expect(reloads.plan(corrected, isGathering: false, at: start + 6) == nil)
        }
        corrected.trackStartDate = start + 1.1
        #expect(reloads.plan(corrected, isGathering: false, at: start + 6) == start + 6)
    }

    /// Spotify starts the next song a little before or after the length of this one says.
    @Test func theNextSongMayStartAMomentEarlyOrLate() {
        var reloads = given()
        var second = playlist().upNext![0]
        second.upNext = [playlist().upNext![1]]
        second.trackStartDate = start + 19.5
        #expect(reloads.plan(second, isGathering: false, at: start + 19.6) == nil)
        #expect(reloads.plan(playlist(), isGathering: false, at: start + 20.4) == nil)
    }
}
