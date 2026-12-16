import Foundation

public struct SpotifyTrack: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var artists: [String]
    public var album: String
    public var artworkURL: URL?
    public var durationMs: Int

    public var artistLine: String { artists.joined(separator: ", ") }

    public init(id: String, name: String, artists: [String], album: String, artworkURL: URL?, durationMs: Int) {
        self.id = id
        self.name = name
        self.artists = artists
        self.album = album
        self.artworkURL = artworkURL
        self.durationMs = durationMs
    }
}

public struct NowPlaying: Sendable {
    public var track: SpotifyTrack
    public var sample: PlaybackSample
    /// Round trip of the request that produced `sample`; bounds its timing error.
    public var rttMs: Int
    /// The type of the device Spotify plays on ("Smartphone", "Computer"...), nil when unknown.
    public var deviceType: String?
    /// The song starts again when it ends. Spotify's queue does not say so.
    public var repeatsSong: Bool

    public init(track: SpotifyTrack, sample: PlaybackSample, rttMs: Int = 200, deviceType: String? = nil, repeatsSong: Bool = false) {
        self.track = track
        self.sample = sample
        self.rttMs = rttMs
        self.deviceType = deviceType
        self.repeatsSong = repeatsSong
    }
}

/// Anything that can say what is playing: the Spotify Web API, or a demo clock.
public protocol NowPlayingSource: Sendable {
    func currentlyPlaying() async throws -> NowPlaying?
}

/// Anything that can say what plays after the current song: Spotify's queue, or the demo.
public protocol UpNextSource: Sendable {
    /// In order, up to the first item that is not a song.
    func upNext() async throws -> [SpotifyTrack]
}

/// A song that has not started, with its lyrics already looked up.
public struct UpNextSong: Hashable, Sendable {
    public var track: SpotifyTrack
    /// Nil when the song has none.
    public var document: LyricsDocument?
}

public protocol AccessTokenProvider: Sendable {
    func accessToken() async throws -> String
    /// Called when Spotify rejected the current token (401) although it had not expired
    /// locally, for example after a server-side revocation. The next call must refresh.
    func invalidateAccessToken() async
}

public extension AccessTokenProvider {
    func invalidateAccessToken() async {}
}

public enum SpotifyError: Error, Equatable, Sendable {
    case unauthorized
    case rateLimited(retryAfter: TimeInterval)
    case http(Int)
    case notConfigured(String)
}

/// Reads the Spotify Web API playback state (`/v1/me/player`). Scope: user-read-playback-state.
/// Unlike `currently-playing` it names the device, which tells music on this phone from
/// music on a computer: Spotify answers for the whole account.
public struct SpotifyClient: NowPlayingSource {
    let tokens: AccessTokenProvider
    let session: URLSession

    public init(tokens: AccessTokenProvider, session: URLSession = .shared) {
        self.tokens = tokens
        self.session = session
    }

    /// Returns nil when nothing is playing or the item is not a track (ads, episodes).
    public func currentlyPlaying() async throws -> NowPlaying? {
        guard let answer = try await get("me/player") else { return nil }
        let rtt = Int(answer.finished.timeIntervalSince(answer.started) * 1000)
        syncLog.notice("RTT \(rtt)")
        let midpoint = answer.started.addingTimeInterval(answer.finished.timeIntervalSince(answer.started) / 2)
        var result = try Self.decode(answer.data, sampledAt: midpoint)
        result?.rttMs = rtt
        return result
    }

    /// Nil when Spotify has nothing to say (204).
    private func get(_ path: String) async throws -> (data: Data, started: Date, finished: Date)? {
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/\(path)")!)
        request.setValue("Bearer \(try await tokens.accessToken())", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 8

        let started = Date()
        let (data, response) = try await session.data(for: request)
        let finished = Date()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        switch status {
        case 200: return (data, started, finished)
        case 204: return nil
        case 401:
            await tokens.invalidateAccessToken()
            throw SpotifyError.unauthorized
        case 429:
            let retry = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 5
            throw SpotifyError.rateLimited(retryAfter: retry)
        default: throw SpotifyError.http(status)
        }
    }

    static func decode(_ data: Data, sampledAt: Date) throws -> NowPlaying? {
        let payload = try JSONDecoder().decode(CurrentlyPlayingPayload.self, from: data)
        guard payload.currently_playing_type == "track", let track = payload.item?.track else { return nil }
        let sample = PlaybackSample(
            trackID: track.id,
            progressMs: payload.progress_ms ?? 0,
            durationMs: track.durationMs,
            isPlaying: payload.is_playing,
            sampledAt: sampledAt
        )
        return NowPlaying(track: track, sample: sample, deviceType: payload.device?.type, repeatsSong: payload.repeat_state == "track")
    }
}

extension SpotifyClient: UpNextSource {
    /// Spotify's queue (`/v1/me/player/queue`, the scope the app already has). An episode or a local
    /// file ends the list: there are no lyrics to look up for it.
    public func upNext() async throws -> [SpotifyTrack] {
        guard let answer = try await get("me/player/queue") else { return [] }
        let queue = try JSONDecoder().decode(QueuePayload.self, from: answer.data).queue.map { $0.item?.track }
        return queue.prefix { $0 != nil }.compactMap { $0 }
    }
}

struct QueuePayload: Decodable {
    /// An episode has other fields than a song.
    struct Entry: Decodable {
        let item: CurrentlyPlayingPayload.Item?
        init(from decoder: Decoder) throws { item = try? CurrentlyPlayingPayload.Item(from: decoder) }
    }
    let queue: [Entry]
}

// Field names follow the Web API response. The playback state is the currently-playing
// object plus the device.
struct CurrentlyPlayingPayload: Decodable {
    struct Device: Decodable { let type: String? }
    let device: Device?
    struct Item: Decodable {
        struct Artist: Decodable { let name: String }
        struct Album: Decodable {
            struct Image: Decodable { let url: String }
            let name: String
            let images: [Image]
        }
        let id: String?
        let name: String
        let duration_ms: Int
        let artists: [Artist]
        let album: Album?

        /// Nil for a local file, which has no ID.
        var track: SpotifyTrack? {
            id.map {
                SpotifyTrack(
                    id: $0,
                    name: name,
                    artists: artists.map(\.name),
                    album: album?.name ?? "",
                    artworkURL: album?.images.first.flatMap { URL(string: $0.url) },
                    durationMs: duration_ms
                )
            }
        }
    }
    let progress_ms: Int?
    let is_playing: Bool
    /// "off", "context" (a playlist or an album) or "track".
    let repeat_state: String?
    let currently_playing_type: String
    let item: Item?
}
