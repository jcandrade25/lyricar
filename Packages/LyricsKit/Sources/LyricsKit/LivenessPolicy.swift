import Foundation

/// Decides how hard Lyricar works, from what the app can see at one moment: who is looking,
/// whether the phone is in a car, and whether Spotify is playing on this phone.
///
/// Pure and given the time by the caller, so the rules are unit tested here; `AppModel` only
/// gathers the signals and applies the decision.
public struct LivenessPolicy: Sendable {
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

    /// Stay asleep until the app is opened.
    public mutating func holdUntilForeground() {
        isHeldUntilForeground = true
    }

    /// The decision for these signals at `now`, remembering activity for later calls.
    public mutating func evaluate(_ signals: Signals, at now: Date) -> Decision {
        // The rules AppModel applied until 8 Dec 2026; LivenessPolicyTests describe the new ones.
        if signals.spotifyPlaying || signals.phoneActive { lastActiveAt = now }
        let recentlyActive = lastActiveAt.map { now.timeIntervalSince($0) < 30 * 60 } ?? false
        let keepAlive = signals.isConnected
            && (signals.liveActivityOn || signals.carPlayConnected || (signals.backgroundSync && recentlyActive))
        return Decision(
            awake: signals.isConnected,
            keepAlive: keepAlive,
            location: keepAlive && signals.liveActivityOn && recentlyActive,
            pollsFast: signals.phoneActive || signals.carPlayConnected,
            isForeground: signals.phoneActive || signals.carPlayConnected || signals.liveActivityOn
        )
    }
}
