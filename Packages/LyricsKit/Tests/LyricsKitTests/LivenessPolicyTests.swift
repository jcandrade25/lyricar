import Foundation
import Testing
@testable import LyricsKit

/// When Lyricar works in the background and when it sleeps. Before these rules, Spotify
/// playing on a computer, or a Live Activity left on, kept the keep-alive and the location
/// session running all day: 7 h 21 min in the background and 17% of the battery on
/// 8 Dec 2026, and closing the app did not stop it.
@Suite struct LivenessPolicyTests {
    let t0 = Date(timeIntervalSince1970: 2_000_000)

    func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    enum Spotify {
        case stopped
        case playing(on: String?)
    }

    /// A signed-in app with the Live Activity and background sync on, the way Lyricar is used.
    /// Unless set, the phone's own audio plays exactly when Spotify plays on a smartphone.
    func signals(
        phoneActive: Bool = false,
        carPlay: Bool = false,
        carAudio: Bool = false,
        spotify: Spotify = .stopped,
        phoneAudio: Bool? = nil,
        liveActivity: Bool = true,
        backgroundSync: Bool = true,
        connected: Bool = true
    ) -> LivenessPolicy.Signals {
        var signals = LivenessPolicy.Signals()
        signals.isConnected = connected
        signals.phoneActive = phoneActive
        signals.carPlayConnected = carPlay
        signals.carAudioRoute = carAudio
        signals.liveActivityOn = liveActivity
        signals.backgroundSync = backgroundSync
        if case .playing(let device) = spotify {
            signals.spotifyPlaying = true
            signals.spotifyDeviceType = device
        }
        signals.phoneAudioPlaying = phoneAudio ?? (signals.spotifyPlaying && signals.spotifyDeviceType == "Smartphone")
        return signals
    }

    let asleep = LivenessPolicy.Decision(awake: false, keepAlive: false, location: false, pollsFast: false, isForeground: false)

    // MARK: Where Spotify plays

    @Test func musicOnThisPhoneKeepsEverythingRunningWhileLocked() {
        var policy = LivenessPolicy()
        let decision = policy.evaluate(signals(spotify: .playing(on: "Smartphone")), at: at(0))
        #expect(decision.awake)
        #expect(decision.keepAlive)
        #expect(decision.location)
        #expect(!decision.pollsFast)
    }

    @Test func spotifyOnAComputerLetsItSleep() {
        var policy = LivenessPolicy()
        _ = policy.evaluate(signals(phoneActive: true), at: at(0))
        let onComputer = signals(spotify: .playing(on: "Computer"))
        #expect(policy.evaluate(onComputer, at: at(9 * 60)).awake)
        #expect(policy.evaluate(onComputer, at: at(10 * 60)) == asleep)
    }

    @Test func aComputerIsNotThisPhoneEvenWhileThePhonePlaysSomethingElse() {
        var policy = LivenessPolicy()
        #expect(policy.evaluate(signals(spotify: .playing(on: "Computer"), phoneAudio: true), at: at(0)) == asleep)
    }

    @Test func anUnknownDeviceDefersToThePhonesAudio() {
        var withAudio = LivenessPolicy()
        #expect(withAudio.evaluate(signals(spotify: .playing(on: nil), phoneAudio: true), at: at(0)).awake)
        var silent = LivenessPolicy()
        #expect(silent.evaluate(signals(spotify: .playing(on: nil), phoneAudio: false), at: at(0)) == asleep)
    }

    @Test func aSilentPhoneMeansSpotifyPlaysOnAnotherPhone() {
        var policy = LivenessPolicy()
        #expect(policy.evaluate(signals(spotify: .playing(on: "Smartphone"), phoneAudio: false), at: at(0)) == asleep)
    }

    /// Spotify built into a car is not this phone, even while the phone plays something else.
    @Test func aCarsOwnSpotifyIsNotThisPhone() {
        var policy = LivenessPolicy()
        #expect(policy.evaluate(signals(spotify: .playing(on: "Automobile"), phoneAudio: true), at: at(0)) == asleep)
    }

    // MARK: The car

    @Test func theCarKeepsItAwakeWithoutLiveActivityOrSync() {
        var policy = LivenessPolicy()
        let decision = policy.evaluate(signals(carAudio: true, liveActivity: false, backgroundSync: false), at: at(0))
        #expect(decision.awake)
        #expect(decision.keepAlive)
        #expect(!decision.location)
    }

    /// Location only starts from the foreground, so it must not stop during a pause in the car:
    /// the Live Activity would freeze when the music comes back on a locked phone.
    @Test func theCarKeepsTheLiveActivityUpdatingThroughALongPause() {
        var policy = LivenessPolicy()
        _ = policy.evaluate(signals(carAudio: true, spotify: .playing(on: "Smartphone")), at: at(0))
        let paused = policy.evaluate(signals(carAudio: true), at: at(40 * 60))
        #expect(paused.awake)
        #expect(paused.keepAlive)
        #expect(paused.location)
    }

    @Test func onlyTheCarPlayScreenPollsFast() {
        var policy = LivenessPolicy()
        #expect(!policy.evaluate(signals(carAudio: true, spotify: .playing(on: "Smartphone")), at: at(0)).pollsFast)
        #expect(policy.evaluate(signals(carPlay: true, carAudio: true, spotify: .playing(on: "Smartphone")), at: at(1)).pollsFast)
    }

    // MARK: Going to sleep

    @Test func sleepsTenMinutesAfterTheMusicStops() {
        var policy = LivenessPolicy()
        _ = policy.evaluate(signals(spotify: .playing(on: "Smartphone")), at: at(0))
        let stillAwake = policy.evaluate(signals(), at: at(599))
        #expect(stillAwake.awake && stillAwake.keepAlive && stillAwake.location)
        #expect(policy.evaluate(signals(), at: at(600)) == asleep)
    }

    @Test func theLiveActivityAloneDoesNotKeepItAwake() {
        var policy = LivenessPolicy()
        _ = policy.evaluate(signals(phoneActive: true), at: at(0))
        #expect(policy.evaluate(signals(), at: at(599)).awake)
        #expect(policy.evaluate(signals(), at: at(600)) == asleep)
    }

    /// iOS relaunches a closed app for the location session it had. Taking that session over
    /// is what kept location on after the app was closed.
    @Test func aLocationRelaunchStaysAsleepUntilTheAppIsOpened() {
        var policy = LivenessPolicy()
        policy.holdUntilForeground()
        let inCarPlaying = signals(carAudio: true, spotify: .playing(on: "Smartphone"))
        #expect(policy.evaluate(inCarPlaying, at: at(0)) == asleep)
        #expect(policy.evaluate(signals(phoneActive: true), at: at(60)).awake)
        let locked = policy.evaluate(inCarPlaying, at: at(120))
        #expect(locked.awake && locked.keepAlive && locked.location)
    }

    /// Opening Lyricar on the CarPlay screen opens the app too: a relaunched process that iOS
    /// kept around must not leave CarPlay frozen until the phone app is opened.
    @Test func openingLyricarOnTheCarPlayScreenEndsTheHold() {
        var policy = LivenessPolicy()
        policy.holdUntilForeground()
        let decision = policy.evaluate(signals(carPlay: true, carAudio: true), at: at(0))
        #expect(decision.awake)
        #expect(decision.keepAlive)
        #expect(decision.pollsFast)
    }

    // MARK: Asked for without opening the app

    /// The Show Lyrics action runs from a Shortcuts automation such as "CarPlay connects", with
    /// the phone locked and often before the music. Nothing else says the app is in use then.
    @Test func askingForTheLyricsWakesItWithThePhoneLockedAndNothingPlaying() {
        var policy = LivenessPolicy()
        #expect(policy.evaluate(signals(), at: at(0)) == asleep)
        policy.lyricsRequested(at: at(1))
        let decision = policy.evaluate(signals(), at: at(2))
        #expect(decision.awake)
        #expect(decision.keepAlive)
        #expect(decision.location)
        #expect(!decision.pollsFast)
    }

    @Test func aRequestCountsAsTenMinutesOfUse() {
        var policy = LivenessPolicy()
        policy.lyricsRequested(at: at(0))
        #expect(policy.evaluate(signals(), at: at(599)).awake)
        #expect(policy.evaluate(signals(), at: at(600)) == asleep)
    }

    /// Asking for the lyrics is the user's doing, like opening the app: a process that iOS
    /// relaunched for a leftover location session must not ignore it.
    @Test func aRequestEndsTheHoldAfterALocationRelaunch() {
        var policy = LivenessPolicy()
        policy.holdUntilForeground()
        policy.lyricsRequested(at: at(0))
        let decision = policy.evaluate(signals(carAudio: true), at: at(1))
        #expect(decision.awake && decision.keepAlive && decision.location)
    }

    @Test func aRequestWhileSignedOutRunsNothing() {
        var policy = LivenessPolicy()
        policy.lyricsRequested(at: at(0))
        #expect(policy.evaluate(signals(connected: false), at: at(1)) == asleep)
    }

    // MARK: Settings and sign-in

    @Test func locationRunsOnlyForTheLiveActivity() {
        var policy = LivenessPolicy()
        let decision = policy.evaluate(signals(spotify: .playing(on: "Smartphone"), liveActivity: false), at: at(0))
        #expect(decision.keepAlive)
        #expect(!decision.location)
    }

    @Test func signedOutRunsNothing() {
        var policy = LivenessPolicy()
        let decision = policy.evaluate(
            signals(phoneActive: true, carPlay: true, spotify: .playing(on: "Smartphone"), connected: false), at: at(0))
        #expect(decision == asleep)
    }

    @Test func theAppInFrontPollsFastAndTicksAtTenHertz() {
        var policy = LivenessPolicy()
        let decision = policy.evaluate(signals(phoneActive: true, liveActivity: false, backgroundSync: false), at: at(0))
        #expect(decision.awake)
        #expect(decision.pollsFast)
        #expect(decision.isForeground)
        #expect(!decision.keepAlive)
    }
}
