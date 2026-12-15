import Foundation

/// Decides how hard Lyricar works, from what the app can see at one moment: who is looking,
/// whether the phone is in a car, and whether Spotify is playing on this phone.
///
/// The app is in use while it is in front, while the phone is in a car (the CarPlay screen
/// or the CarPlay audio route), while Spotify plays on this phone, and when the user asks for
/// the lyrics without opening it (the Show Lyrics action). Ten minutes after the last of those
/// it goes to sleep: no polling, no keep-alive, no location, and the app ends the Live
/// Activity. Spotify answers for the whole account, so music on a computer does not count, and
/// neither does a Live Activity left on: those two kept the keep-alive and the location session
/// running all day before (7 h 21 min in the background on 8 Dec 2026).
///
/// Pure and given the time by the caller, so the rules are unit tested here; `AppModel` only
/// gathers the signals and applies the decision.
public struct LivenessPolicy: Sendable {
    /// How long the app stays awake after it was last in use, so a pause or a stop for fuel
    /// does not end the Live Activity.
    public static let sleepAfter: TimeInterval = 10 * 60

    /// What the app observes at one moment.
    public struct Signals: Equatable, Sendable {
        /// Signed in to Spotify, or the demo clock.
        public var isConnected = false
        /// The phone app is in front.
        public var phoneActive = false
        /// The Lyricar CarPlay app is on the car screen.
        public var carPlayConnected = false
        /// The phone's audio goes to a car (the CarPlay audio route), whatever the car screen shows.
        public var carAudioRoute = false
        /// Another app plays audio on this phone (`AVAudioSession`).
        public var phoneAudioPlaying = false
        /// Spotify reports playback, on whatever device.
        public var spotifyPlaying = false
        /// The type of the device Spotify plays on, as the Web API names it ("Smartphone",
        /// "Computer", "Speaker"...), nil when the answer did not say.
        public var spotifyDeviceType: String?
        /// The Live Activity button.
        public var liveActivityOn = false
        /// The background sync setting.
        public var backgroundSync = false

        public init() {}
    }

    /// What to run.
    public struct Decision: Equatable, Sendable {
        /// Poll Spotify and track lines. False is asleep: nothing runs until something wakes the app.
        public var awake: Bool
        /// Play the silence that keeps the process running in the background.
        public var keepAlive: Bool
        /// Keep the location session that gets Live Activity updates through while locked.
        public var location: Bool
        /// Poll every second, because someone is looking.
        public var pollsFast: Bool
        /// Track line changes at 10 Hz.
        public var isForeground: Bool
    }

    /// The last moment the app was in use.
    public private(set) var lastActiveAt: Date?
    /// iOS relaunched the app in the background for its location session.
    public private(set) var isHeldUntilForeground = false

    public init() {}

    /// Stay asleep until the user opens the app, on the phone or on the CarPlay screen, or asks
    /// for the lyrics. For a relaunch by Core Location: the user closed the app, or iOS did,
    /// while a location session ran, and taking that session over is what kept location on after
    /// the app was closed.
    public mutating func holdUntilForeground() {
        isHeldUntilForeground = true
    }

    /// The user asked for the lyrics without opening the app: the Show Lyrics action, which a
    /// Shortcuts automation runs when the phone connects to CarPlay, usually locked and before
    /// the music. That is use, like opening it: it stays awake for the ten minutes the music and
    /// the car's audio route have to show up.
    public mutating func lyricsRequested(at now: Date) {
        isHeldUntilForeground = false
        lastActiveAt = now
    }

    /// The decision for these signals at `now`, remembering activity for later calls.
    public mutating func evaluate(_ signals: Signals, at now: Date) -> Decision {
        if signals.phoneActive || signals.carPlayConnected { isHeldUntilForeground = false }
        let inCar = signals.carPlayConnected || signals.carAudioRoute
        if !isHeldUntilForeground, signals.phoneActive || inCar || Self.isPlayingHere(signals) {
            lastActiveAt = now
        }
        let recentlyActive = lastActiveAt.map { now.timeIntervalSince($0) < Self.sleepAfter } ?? false
        let awake = signals.isConnected && !isHeldUntilForeground && recentlyActive
        // In the car the keep-alive runs without either setting: the CarPlay screen and the
        // dashboard widget follow the song only while the process does.
        let keepAlive = awake && (signals.liveActivityOn || signals.backgroundSync || inCar)
        return Decision(
            awake: awake,
            keepAlive: keepAlive,
            location: keepAlive && signals.liveActivityOn,
            pollsFast: awake && (signals.phoneActive || signals.carPlayConnected),
            isForeground: awake && (signals.phoneActive || signals.carPlayConnected || signals.liveActivityOn)
        )
    }

    /// Spotify plays on this phone: it says it plays, the phone's own audio agrees, and the
    /// device it names, if any, can be a phone. A smartphone with a silent phone is another phone.
    static func isPlayingHere(_ signals: Signals) -> Bool {
        guard signals.spotifyPlaying, signals.phoneAudioPlaying else { return false }
        guard let type = signals.spotifyDeviceType?.lowercased() else { return true }
        return !notThisPhone.contains(type)
    }

    /// Spotify Web API device types that are never this phone. Anything else, including a
    /// type Spotify adds later, defers to the phone's audio. "Automobile" is Spotify built into
    /// a car; in CarPlay the car's audio route keeps the app awake whatever the type says.
    static let notThisPhone: Set<String> = [
        "computer", "tablet", "speaker", "tv", "avr", "stb", "audiodongle", "gameconsole", "castvideo", "castaudio",
        "automobile",
    ]
}
