import Foundation
import Testing
@testable import LyricsKit

private func track(_ name: String, seconds: Int = 200) -> SpotifyTrack {
    SpotifyTrack(id: "id of \(name)", name: name, artists: ["A"], album: "", artworkURL: nil, durationMs: seconds * 1000)
}

private func now(_ track: SpotifyTrack, at seconds: Int = 10, playing: Bool = true) -> NowPlaying {
    let sample = PlaybackSample(trackID: track.id, progressMs: seconds * 1000, durationMs: track.durationMs, isPlaying: playing, sampledAt: Date())
    return NowPlaying(track: track, sample: sample, rttMs: 20, deviceType: "Smartphone")
}

/// Says which songs come next, like Spotify's queue, and counts how often it was asked.
private final class Queue: NowPlayingSource, UpNextSource, @unchecked Sendable {
    private let lock = NSLock()
    private var songs: [SpotifyTrack]
    private var error: Error?
    private var count = 0

    init(_ songs: [SpotifyTrack] = [], failing error: Error? = nil) {
        self.songs = songs
        self.error = error
    }

    var asked: Int { lock.withLock { count } }
    func set(_ songs: [SpotifyTrack]) { lock.withLock { self.songs = songs } }

    func currentlyPlaying() async throws -> NowPlaying? { nil }
    func upNext() async throws -> [SpotifyTrack] {
        try lock.withLock {
            count += 1
            if let error { throw error }
            return songs
        }
    }
}

/// LRCLIB for invented songs: one line each, none for "instrumental", no network for "unreachable".
private final class AnySongProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "track_name" }?.value ?? ""
        if name == "unreachable" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let known = url.path == "/api/get" && name != "instrumental"
        let body = known ? #"{"duration":200,"instrumental":false,"syncedLyrics":"[00:01.00]\#(name) is sung"}"# : "[]"
        let status = known || url.path == "/api/search" ? 200 : 404
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The engine looks up the next songs ahead of time: the widgets run into them without waiting for
/// iOS, and every screen has the lyrics the moment a song starts.
@MainActor @Suite struct UpNextTests {
    private func engine(on queue: Queue) -> LyricsEngine {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnySongProtocol.self]
        let engine = LyricsEngine(lyricsSource: LRCLibClient(session: URLSession(configuration: configuration)),
                                  offsets: UserDefaults(suiteName: "lyricar.tests.\(UUID())")!)
        engine.connect(queue)
        engine.stop() // Drive polls by hand.
        return engine
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func theSnapshotCarriesTheNextSongsWithTheirLyrics() async throws {
        let names = ["three", "four", "five", "six", "seven"]
        let engine = engine(on: Queue([track("two", seconds: 100)] + names.map { track($0) }))
        engine.apply(now(track("one")))
        try await waitUntil { engine.upNext.count == 5 && engine.status == .ready }

        let snapshot = try #require(engine.snapshot())
        let next = try #require(snapshot.upNext)
        #expect(next.map(\.trackName) == ["two", "three", "four", "five", "six"])
        #expect(next.map { $0.document?.lines.first?.text } == next.map { "\($0.trackName) is sung" })
        #expect(next.map(\.isPlaying) == [true, true, true, true, true])
        // Each starts when the one before ends.
        #expect(abs(next[0].trackStartDate.timeIntervalSince(snapshot.trackEndDate)) < 0.01)
        #expect(abs(next[1].trackStartDate.timeIntervalSince(snapshot.trackEndDate) - 100) < 0.01)
        #expect(abs(next[2].trackStartDate.timeIntervalSince(snapshot.trackEndDate) - 300) < 0.01)
    }

    @Test func aPausedSongHasNoNextOneYet() async throws {
        let queue = Queue([track("two")])
        let engine = engine(on: queue)
        engine.apply(now(track("one"), playing: false))
        try await Task.sleep(for: .milliseconds(100))
        #expect(queue.asked == 0)

        engine.apply(now(track("one")))
        try await waitUntil { !engine.upNext.isEmpty }
        #expect(engine.snapshot()?.upNext?.map(\.trackName) == ["two"])
        engine.apply(now(track("one"), playing: false))
        #expect(engine.snapshot()?.upNext == nil)
    }

    @Test func aQueuedSongStartsWithItsLyrics() async throws {
        let queue = Queue([track("two"), track("three"), track("four")])
        let engine = engine(on: queue)
        engine.apply(now(track("one")))
        try await waitUntil { engine.upNext.count == 3 }

        queue.set([track("three"), track("four"), track("five")])
        engine.apply(now(track("two"), at: 0))
        #expect(engine.status == .ready)
        #expect(engine.document?.lines.first?.text == "two is sung")
        #expect(engine.upNext.map(\.track.name) == ["three", "four"])
        try await waitUntil { engine.upNext.count == 3 }
        #expect(engine.upNext.map(\.track.name) == ["three", "four", "five"])
    }

    /// A widget refresh takes what is there by then, so the list grows as lyrics come in. It never
    /// gets shorter on the way to a longer one: that would look like a song that will not come.
    @Test func theListGrowsAsLyricsComeIn() async throws {
        let queue = Queue([track("two"), track("three"), track("four")])
        let engine = engine(on: queue)
        var heard: [[String]] = []
        engine.observe { [weak engine] change in
            if change == .upNext, let engine { heard.append(engine.upNext.map(\.track.name)) }
        }
        engine.apply(now(track("one")))
        try await waitUntil { heard.count == 3 }
        #expect(heard == [["two"], ["two", "three"], ["two", "three", "four"]])

        heard = []
        queue.set([track("three"), track("four"), track("five")])
        engine.apply(now(track("two"), at: 0))
        try await waitUntil { !heard.isEmpty }
        #expect(heard == [["three", "four", "five"]])
    }

    /// A refresh waits a moment for what belongs in it. A song of the queue has that already.
    @Test func knowsWhetherMoreIsOnItsWay() async throws {
        let queue = Queue([track("two"), track("three"), track("four")])
        let engine = engine(on: queue)
        engine.apply(now(track("one")))
        #expect(engine.isGathering)
        try await waitUntil { !engine.isGathering }
        #expect(engine.status == .ready)
        #expect(engine.upNext.count >= 2)

        try await waitUntil { engine.upNext.count == 3 }
        engine.apply(now(track("two"), at: 0))
        #expect(!engine.isGathering)

        // The end of a playlist: nothing more to wait for.
        queue.set([])
        engine.apply(now(track("last"), at: 0))
        #expect(engine.isGathering)
        try await waitUntil { !engine.isGathering }
        #expect(!engine.isGathering)

        // Nothing plays any more.
        engine.apply(now(track("one"), at: 0))
        #expect(engine.isGathering)
        engine.apply(nil)
        #expect(!engine.isGathering)

        // A song on repeat needs nothing from the queue.
        var repeating = now(track("one"), at: 0)
        repeating.repeatsSong = true
        engine.apply(repeating)
        #expect(!engine.isGathering)
    }

    @Test func aSongFromElsewhereForgetsTheOldQueue() async throws {
        let queue = Queue([track("two"), track("three")])
        let engine = engine(on: queue)
        engine.apply(now(track("one")))
        try await waitUntil { engine.upNext.count == 2 }

        queue.set([])
        engine.apply(now(track("elsewhere"), at: 0))
        #expect(engine.upNext.isEmpty)
    }

    /// The queue names the songs after it all the same, and the widgets would run into those.
    @Test func aSongOnRepeatIsItsOwnNextSong() async throws {
        let engine = engine(on: Queue([track("two"), track("three")]))
        var playing = now(track("one"))
        playing.repeatsSong = true
        engine.apply(playing)
        try await waitUntil { engine.upNext.count == 2 && engine.status == .ready }
        let snapshot = try #require(engine.snapshot())
        let next = try #require(snapshot.upNext)
        #expect(Set(next.map(\.trackName)) == ["one"])
        #expect(next.first?.document == snapshot.document)
        #expect(abs(next[0].trackStartDate.timeIntervalSince(snapshot.trackEndDate)) < 0.01)
        #expect(abs(next[1].trackStartDate.timeIntervalSince(snapshot.trackEndDate) - 200) < 0.01)

        var heard: [LyricsEngine.Change] = []
        engine.observe { heard.append($0) }
        engine.apply(now(track("one"), at: 10))
        #expect(heard.contains(.upNext), "the widgets hear that it ends after all")
        #expect(engine.snapshot()?.upNext?.map(\.trackName) == ["two", "three"])
    }

    /// The Web API is rate limited, so the queue is asked for once per song, refused or not.
    @Test func asksOncePerSong() async throws {
        let queue = Queue(failing: SpotifyError.rateLimited(retryAfter: 60))
        let engine = engine(on: queue)
        engine.apply(now(track("one")))
        try await waitUntil { queue.asked > 0 && engine.status == .ready }
        engine.apply(now(track("one"), at: 12))
        engine.apply(now(track("one"), at: 14))
        try await Task.sleep(for: .milliseconds(100))
        #expect(queue.asked == 1)
        #expect(engine.upNext.isEmpty)
        #expect(engine.status == .ready)

        engine.apply(now(track("two"), at: 0))
        try await waitUntil { queue.asked > 1 }
        #expect(queue.asked == 2)
    }

    /// A song without lyrics is an answer; no network is not, and is asked again when the song starts.
    @Test func aFailedLookupEndsTheListAndIsNotRemembered() async throws {
        let queue = Queue([track("instrumental"), track("unreachable"), track("four")])
        let engine = engine(on: queue)
        engine.apply(now(track("one")))
        try await waitUntil { !engine.upNext.isEmpty }
        #expect(engine.upNext.map(\.track.name) == ["instrumental"])
        #expect(engine.upNext.first?.document == nil)

        engine.apply(now(track("unreachable"), at: 0))
        #expect(engine.status == .loadingLyrics)
    }

    @Test func aFailedLookupKeepsTheSongsItHad() async throws {
        let queue = Queue([track("two"), track("three"), track("four")])
        let engine = engine(on: queue)
        engine.apply(now(track("one")))
        try await waitUntil { engine.upNext.count == 3 }

        queue.set([track("three"), track("unreachable"), track("four")])
        engine.apply(now(track("two"), at: 0))
        try await waitUntil { queue.asked == 2 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(engine.upNext.map(\.track.name) == ["three", "four"])
    }

    /// Widgets read the snapshot when a change is announced. A song whose lyrics were looked up ahead
    /// announces both at once, and used to do it before the play state was in.
    @Test func aNewSongIsAnnouncedAlreadyPlaying() async throws {
        let engine = engine(on: Queue([track("two")]))
        var heard: [(change: LyricsEngine.Change, playing: Bool)] = []
        engine.observe { [weak engine] change in heard.append((change, engine?.isPlaying == true)) }
        engine.apply(now(track("one")))
        #expect(heard.first { $0.change == .track }?.playing == true)

        try await waitUntil { heard.contains { $0.change == .upNext } }
        #expect(heard.contains { $0.change == .upNext })
        #expect(!engine.upNext.isEmpty)
    }
}

/// Answers with a queue that holds a song, an episode and another song, or refuses.
private final class SpotifyQueueProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let refused = request.value(forHTTPHeaderField: "Authorization") == "Bearer refused"
        let song = #"{"type":"track","id":"t2","name":"Next","duration_ms":1000,"artists":[{"name":"A"}],"album":{"name":"B","images":[]}}"#
        let episode = #"{"type":"episode","id":"e1","name":"Talk","duration_ms":1000,"show":{"name":"S"}}"#
        let body = request.url?.path == "/v1/me/player/queue" ? #"{"currently_playing":null,"queue":[\#(song),\#(episode),\#(song)]}"# : "{}"
        let response = HTTPURLResponse(url: request.url!, statusCode: refused ? 429 : 200, httpVersion: nil,
                                       headerFields: refused ? ["Retry-After": "7"] : nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private struct FixedToken: AccessTokenProvider {
    var token: String
    func accessToken() async throws -> String { token }
}

@Suite struct SpotifyQueueTests {
    private func client(token: String = "token") -> SpotifyClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SpotifyQueueProtocol.self]
        return SpotifyClient(tokens: FixedToken(token: token), session: URLSession(configuration: configuration))
    }

    /// An episode, which has other fields, must not lose the songs before it.
    @Test func readsTheQueueUpToTheFirstThingThatIsNotASong() async throws {
        let songs = try await client().upNext()
        #expect(songs == [SpotifyTrack(id: "t2", name: "Next", artists: ["A"], album: "B", artworkURL: nil, durationMs: 1000)])
    }

    @Test func readsWhetherTheSongIsOnRepeat() throws {
        func repeats(_ state: String) throws -> Bool? {
            let song = #"{"id":"t","name":"N","duration_ms":1000,"artists":[{"name":"A"}],"album":{"name":"B","images":[]}}"#
            let json = #"{\#(state)"is_playing":true,"currently_playing_type":"track","progress_ms":0,"item":\#(song)}"#
            return try SpotifyClient.decode(Data(json.utf8), sampledAt: Date())?.repeatsSong
        }
        #expect(try repeats(#""repeat_state":"track","#) == true)
        #expect(try repeats(#""repeat_state":"context","#) == false)
        #expect(try repeats(#""repeat_state":"off","#) == false)
        #expect(try repeats("") == false)
    }

    @Test func aRefusalIsReportedAsOne() async {
        await #expect(throws: SpotifyError.rateLimited(retryAfter: 7)) { try await client(token: "refused").upNext() }
    }
}
