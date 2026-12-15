import Foundation

/// Everything a widget needs to render lyrics without the app running.
/// Written to the App Group by the app, read by the widget extension.
public struct LyricsSnapshot: Codable, Hashable, Sendable {
    public var trackName: String
    public var artist: String
    public var provider: String
    public var document: LyricsDocument?
    public var isPlaying: Bool
    public var durationMs: Int
    /// Wall-clock moment the track was at 0 ms. Only meaningful while playing.
    public var trackStartDate: Date
    /// Position to show while paused.
    public var pausedPositionMs: Int
    public var updatedAt: Date
    /// The songs that follow, each starting when the one before it ends, so a widget runs into the
    /// next song by itself. Nil while paused, and in snapshots saved by older builds.
    public var upNext: [LyricsSnapshot]?

    public init(trackName: String, artist: String, provider: String, document: LyricsDocument?, isPlaying: Bool,
                durationMs: Int, trackStartDate: Date, pausedPositionMs: Int, updatedAt: Date, upNext: [LyricsSnapshot]? = nil) {
        self.trackName = trackName
        self.artist = artist
        self.provider = provider
        self.document = document
        self.isPlaying = isPlaying
        self.durationMs = durationMs
        self.trackStartDate = trackStartDate
        self.pausedPositionMs = pausedPositionMs
        self.updatedAt = updatedAt
        self.upNext = upNext
    }

    /// App Group shared by the app and the widget extension. Read from the `LyricarAppGroup`
    /// Info.plist key, which the build derives from `LYRICAR_BUNDLE_PREFIX`. Without the key
    /// (tests, other hosts) it falls back to `group.` plus the app's bundle ID.
    public static let appGroup: String = {
        if let group = Bundle.main.object(forInfoDictionaryKey: "LyricarAppGroup") as? String, !group.isEmpty {
            return group
        }
        var id = Bundle.main.bundleIdentifier ?? "lyricar"
        for suffix in [".widgets", ".uitests"] where id.hasSuffix(suffix) {
            id.removeLast(suffix.count)
        }
        return "group." + id
    }()
    static let key = "lyrics.snapshot.v1"

    public var trackEndDate: Date { trackStartDate.addingTimeInterval(Double(durationMs) / 1000) }

    public func positionMs(at date: Date) -> Int {
        guard isPlaying else { return pausedPositionMs }
        return min(durationMs, max(0, Int(date.timeIntervalSince(trackStartDate) * 1000)))
    }

    /// What a widget shows from `date` on: a line of `song`, or its title while no line is sung.
    public struct Step: Sendable {
        public var date: Date
        public var song: LyricsSnapshot
        public var lineIndex: Int?
    }

    /// What a widget shows and when. At `refreshAt` it asks for more; nil when only the app can
    /// say what comes next.
    public struct Schedule: Sendable {
        public var steps: [Step]
        public var refreshAt: Date?
    }

    /// The most steps in one widget timeline: about four songs. One that fills up continues from
    /// its last step instead of freezing there.
    public static let timelineLimit = 200

    /// The song that plays at `date`, as far as this snapshot knows, and the ones after it.
    func songs(from date: Date) -> ArraySlice<LyricsSnapshot> {
        let all = [self] + (isPlaying ? upNext ?? [] : [])
        return all[(all.lastIndex { $0.trackStartDate <= date } ?? 0)...]
    }

    /// The music stopped at `date`: the line it had reached, and no songs after it.
    public func paused(at date: Date) -> LyricsSnapshot {
        let songs = songs(from: date)
        guard isPlaying, var song = songs.first, let last = songs.last, date < last.trackEndDate else { return self }
        song.pausedPositionMs = song.positionMs(at: date)
        song.isPlaying = false
        song.upNext = nil
        return song
    }

    /// The timeline of a widget: one step now, one at each line and one at each song change, through
    /// this song and the ones in `upNext`. WidgetKit renders them on schedule, so the widget follows
    /// the music with the app asleep. In the background iOS runs a refresh when it sees fit: on
    /// 13 Dec 2026 it ran 22 of 270, nine minutes late on average, so a timeline that ended with its
    /// song left the next ones without lyrics.
    public func schedule(from now: Date, limit: Int = timelineLimit) -> Schedule {
        guard isPlaying else {
            return Schedule(steps: [Step(date: now, song: self, lineIndex: document?.lineIndex(at: pausedPositionMs))], refreshAt: nil)
        }
        let songs = Array(songs(from: now))
        let last = songs[songs.count - 1]
        guard now < last.trackEndDate else {
            return Schedule(steps: [Step(date: now, song: last, lineIndex: nil)], refreshAt: nil)
        }
        var steps: [Step] = []
        for (index, song) in songs.enumerated() {
            let next = index + 1 < songs.count ? songs[index + 1].trackStartDate : song.trackEndDate
            steps += song.timeline(from: index == 0 ? now : song.trackStartDate)
                .filter { $0.date < next }
                .map { Step(date: $0.date, song: song, lineIndex: $0.lineIndex) }
        }
        steps.append(Step(date: last.trackEndDate, song: last, lineIndex: nil))
        guard steps.count <= limit else {
            return Schedule(steps: Array(steps.prefix(limit)), refreshAt: steps[limit - 1].date)
        }
        return Schedule(steps: steps, refreshAt: last.trackEndDate.addingTimeInterval(2))
    }

    /// The steps of this song alone: one at `now`, then one at each upcoming line start until the
    /// track ends or `limit` is reached.
    public func timeline(from now: Date, limit: Int = timelineLimit) -> [(date: Date, lineIndex: Int?)] {
        let first = (now, document?.lineIndex(at: positionMs(at: now)))
        guard isPlaying, let document, document.syncType == .lineSynced, now < trackEndDate else { return [first] }

        let position = positionMs(at: now)
        let upcoming = document.lines
            .filter { $0.startMs > position }
            .prefix(limit - 1)
            .map { (trackStartDate.addingTimeInterval(Double($0.startMs) / 1000), Optional($0.id)) }
        return [first] + upcoming
    }

    public func save(to defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) {
        guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }

    public static func load(from defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> LyricsSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(LyricsSnapshot.self, from: data)
    }

    public static let placeholder = LyricsSnapshot(
        trackName: "Open Road",
        artist: "Lyricar",
        provider: "LRCLIB",
        document: LyricsDocument(syncType: .lineSynced, lines: [
            LyricLine(id: 0, startMs: 0, text: "Headlights on an empty road"),
            LyricLine(id: 1, startMs: 4000, text: "Every mile a line I know"),
            LyricLine(id: 2, startMs: 9000, text: "Radio low, the city sleeps"),
            LyricLine(id: 3, startMs: 13000, text: "Sing it back before it fades"),
        ], provider: "LRCLIB"),
        isPlaying: false,
        durationMs: 243_000,
        trackStartDate: .distantPast,
        pausedPositionMs: 5000,
        updatedAt: .distantPast
    )
}
