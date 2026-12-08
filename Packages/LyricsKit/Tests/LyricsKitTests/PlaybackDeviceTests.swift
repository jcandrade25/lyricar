import Foundation
import Testing
@testable import LyricsKit

/// Answers every request with a playback state on a smartphone and records which paths were asked.
final class PlayerStateProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var paths: [String] = []
    static var requestedPaths: [String] { lock.withLock { paths } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.withLock { Self.paths.append(request.url?.path ?? "") }
        let body = """
        {"device":{"id":"d1","is_active":true,"name":"Phone","type":"Smartphone"},
         "progress_ms":1000,"is_playing":true,"currently_playing_type":"track",
         "item":{"id":"t","name":"Song","duration_ms":200000,"artists":[{"name":"A"}],"album":null}}
        """
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Spotify answers for the whole account. The app sleeps when the music plays on another
/// device, so every poll must say which device that is.
struct PlaybackDeviceTests {
    /// `currently-playing` has no device; the playback state (`/v1/me/player`) does, with the
    /// same scopes the app already asks for.
    @Test func pollsThePlaybackStateThatNamesTheDevice() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlayerStateProtocol.self]
        let client = SpotifyClient(tokens: CountingTokens(), session: URLSession(configuration: configuration))
        let now = try #require(try await client.currentlyPlaying())
        #expect(PlayerStateProtocol.requestedPaths.last == "/v1/me/player")
        #expect(now.deviceType == "Smartphone")
    }
}

@MainActor @Suite struct EngineDeviceTests {
    func playing(on device: String?) -> NowPlaying {
        let track = SpotifyTrack(id: "t", name: "Song", artists: ["A"], album: "B", artworkURL: nil, durationMs: 200_000)
        let sample = PlaybackSample(trackID: "t", progressMs: 10_000, durationMs: 200_000, isPlaying: true, sampledAt: Date())
        return NowPlaying(track: track, sample: sample, rttMs: 20, deviceType: device)
    }

    @Test func remembersTheDeviceOfTheLastAnswer() {
        let engine = LyricsEngine(offsets: UserDefaults(suiteName: "lyricar.tests.\(UUID())")!)
        engine.apply(playing(on: "Computer"))
        #expect(engine.playbackDeviceType == "Computer")
        engine.apply(playing(on: "Smartphone"))
        #expect(engine.playbackDeviceType == "Smartphone")
        engine.apply(nil)
        #expect(engine.playbackDeviceType == nil)
    }
}
