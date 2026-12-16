#if DEBUG
import Foundation
import Testing
@testable import LyricsKit

/// iOS publishes 240 updates an hour for a Live Activity, then one every 15 seconds. On 15 Dec 2026
/// an update per line spent that in nineteen minutes. So an update carries the next lines too, and
/// the card shows each one at its moment by itself.
@MainActor @Suite struct CardLinesTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// A song with a line every five seconds, as a card gets it while line `index` is sung.
    private func card(at index: Int, of count: Int = 40, carrying limit: Int = CardLines.limit, late: TimeInterval = 0) -> CardLines {
        let ahead = (index + 1..<max(index + 1, count)).map {
            CardLines.Line(text: "line \($0)", startsAt: start.addingTimeInterval(Double($0) * 5 + late))
        }
        return CardLines(index: index, ahead: Array(ahead.prefix(limit)), runsOutAt: ahead.dropFirst(limit).first?.startsAt)
    }

    @Test func aLineTheCardAlreadyHasNeedsNoUpdate() {
        #expect(!card(at: 3).needsUpdate(for: card(at: 3)))
        #expect(!card(at: 3).needsUpdate(for: card(at: 4)))
        #expect(!card(at: 3).needsUpdate(for: card(at: 10)))
    }

    /// Before the last one is sung, so a late update still finds lines on the card.
    @Test func aCardAboutToRunOutNeedsOne() {
        let sent = card(at: 3)
        let last = 3 + CardLines.limit
        #expect(sent.needsUpdate(for: card(at: last - 2)))
        #expect(sent.needsUpdate(for: card(at: last)))
        #expect(sent.needsUpdate(for: card(at: last + 5)), "it ran out while iOS held the app")
    }

    /// The whole of a song costs one update every nine lines or so instead of one per line.
    @Test func aSongOfFortyLinesCostsFiveUpdates() {
        var sent = card(at: -1)
        var updates = 1
        for index in 0..<40 where sent.needsUpdate(for: card(at: index)) {
            sent = card(at: index)
            updates += 1
        }
        #expect(updates <= 5)
        #expect(sent.runsOutAt == nil, "it ended with the rest of the song")
    }

    @Test func theRestOfTheSongNeedsNoMore() {
        let sent = card(at: 30)
        #expect(sent.runsOutAt == nil)
        for index in 31..<40 { #expect(!sent.needsUpdate(for: card(at: index))) }
    }

    /// A poll can correct the clock a little without it being a seek.
    @Test func aCorrectedClockNeedsOneOnlyWhenItShows() {
        #expect(!card(at: 3).needsUpdate(for: card(at: 4, late: 0.1)))
        #expect(card(at: 3).needsUpdate(for: card(at: 4, late: 0.6)))
        #expect(card(at: 3).needsUpdate(for: card(at: 4, late: -0.6)))
    }

    @Test func aLineBeforeTheCardsNeedsOne() {
        #expect(card(at: 10).needsUpdate(for: card(at: 2)))
    }

    /// Twenty minutes of an update per line on the Lock Screen, then the car.
    @Test func anActivityThatSpentItsUpdatesIsWornForAnHour() {
        var budget = CardBudget()
        for second in 0..<120 { budget.spend(at: start.addingTimeInterval(Double(second))) }
        #expect(!budget.isRunningLow(at: start.addingTimeInterval(120)))
        budget.spend(at: start.addingTimeInterval(120))
        #expect(budget.isRunningLow(at: start.addingTimeInterval(1800)))
        #expect(!budget.isRunningLow(at: start.addingTimeInterval(3800)))
    }

    /// Out of a car every line gets an update, for the always-on display. Near the limit only one
    /// every fifteen seconds does, which iOS publishes even past it.
    @Test func anActivityNearTheLimitSavesWhatIsLeft() {
        var budget = CardBudget()
        for second in 0..<200 { budget.spend(at: start.addingTimeInterval(Double(second))) }
        #expect(!budget.isNearlySpent(at: start.addingTimeInterval(200)))
        budget.spend(at: start.addingTimeInterval(200))
        #expect(budget.isNearlySpent(at: start.addingTimeInterval(201)))
        #expect(!budget.hasRested(at: start.addingTimeInterval(214)))
        #expect(budget.hasRested(at: start.addingTimeInterval(215)))
        #expect(!budget.isNearlySpent(at: start.addingTimeInterval(3900)))
    }

    private func engine(at seconds: Int, playing: Bool = true, song track: SpotifyTrack = DemoSong.track) async throws -> LyricsEngine {
        let engine = LyricsEngine(lyricsSource: DemoSong.client(), offsets: UserDefaults(suiteName: "lyricar.tests.\(UUID())")!)
        let sample = PlaybackSample(trackID: track.id, progressMs: seconds * 1000, durationMs: track.durationMs, isPlaying: playing, sampledAt: Date())
        engine.apply(NowPlaying(track: track, sample: sample, rttMs: 20, deviceType: "Smartphone"))
        let deadline = Date().addingTimeInterval(5)
        while engine.status == .loadingLyrics, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        return engine
    }

    @Test func theCardGetsTheNextLinesWithTheirTimes() async throws {
        let engine = try await engine(at: 10)
        let card = engine.cardLines()
        #expect(engine.currentLine?.text == "Every exit sign reads slow")
        #expect(card.index == engine.currentIndex)
        #expect(card.ahead.prefix(2).map(\.text) == ["Radio is half asleep", "Humming songs I almost know"])
        let music = try #require(engine.trackStartDate())
        let first = try #require(card.ahead.first)
        #expect(abs(first.startsAt.timeIntervalSince(music) - 12.1) < 0.01)
        #expect(card.ahead.count == CardLines.limit)
        #expect(card.runsOutAt != nil)
        #expect(card.ahead.map(\.text).contains("\u{266A}"), "a gap without words is a line too")
    }

    /// With an update per line the other lines are only work: iOS draws every one of them.
    @Test func aCardThatGetsEveryLineCarriesNoOther() async throws {
        let engine = try await engine(at: 10)
        let card = engine.cardLines(ahead: 0)
        #expect(card.index == engine.currentIndex)
        #expect(card.ahead.isEmpty)
        let music = try #require(engine.trackStartDate())
        let next = try #require(card.runsOutAt)
        #expect(abs(next.timeIntervalSince(music) - 12.1) < 0.01, "the next line starts then")
        #expect(card.needsUpdate(for: engine.cardLines()), "in a car it gets the next lines at once")
    }

    @Test func pausedMusicAndSongsWithoutLyricsCarryNone() async throws {
        let paused = try await engine(at: 10, playing: false)
        #expect(paused.currentLine != nil)
        #expect(paused.cardLines().ahead.isEmpty)
        let other = SpotifyTrack(id: "other", name: "Some Other Song", artists: ["Someone"], album: "", artworkURL: nil, durationMs: 200_000)
        let wordless = try await engine(at: 10, song: other)
        #expect(wordless.status == .noLyrics)
        #expect(wordless.cardLines().ahead.isEmpty)
    }

    /// iOS refuses an activity whose content takes more than 4 KB, and the names, the line being sung
    /// and the one after it need their part of that.
    @Test func longLinesLeaveRoomForTheRest() throws {
        let long = String(repeating: "\u{6B4C}", count: 200)
        let lines = (0..<40).map { LyricLine(id: $0, startMs: $0 * 5000, text: long) }
        let card = CardLines(after: 0, in: lines, musicStart: start, songMs: 200_000)
        #expect(!card.ahead.isEmpty)
        #expect(card.runsOutAt == card.ahead.last?.startsAt.addingTimeInterval(5))
        let encoded = try JSONEncoder().encode(card.ahead)
        #expect(encoded.count < 2600)
    }

    /// Lyrics timed for a longer release of the song.
    @Test func linesPastTheEndOfTheSongAreLeftOut() {
        let lines = (0..<10).map { LyricLine(id: $0, startMs: $0 * 5000, text: "line \($0)") }
        let card = CardLines(after: 0, in: lines, musicStart: start, songMs: 22_000)
        #expect(card.ahead.map(\.text) == ["line 1", "line 2", "line 3", "line 4"])
        #expect(card.runsOutAt == nil)
    }
}
#endif
