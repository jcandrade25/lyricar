import ActivityKit
import AVFoundation
import Foundation
import LyricsKit
import UIKit
import Observation
import os

private let syncLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "lyricar", category: "intent")

/// Process-wide owner of the engine. The phone scene and the CarPlay scene
/// both read from the same instance, so they never disagree about the line.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    #if DEBUG
    /// `-LyricarDemoSong` answers lyrics lookups from the invented demo song, offline.
    let engine = LyricsEngine(lyricsSource: DemoSource.playsSong ? DemoSong.client() : LRCLibClient())
    #else
    let engine = LyricsEngine()
    #endif
    @ObservationIgnored let liveActivity: LiveActivityController
    @ObservationIgnored let widgets: WidgetBridge
    @ObservationIgnored let keepAlive = BackgroundKeepAlive()
    @ObservationIgnored let location = LocationKeepAlive()
    @ObservationIgnored private(set) var auth: SpotifyAuth?

    private(set) var isConnected = false
    private(set) var connectionNote: String?

    /// The Live Activity button. Saved, because an activity does not outlive everything: iOS
    /// ends it after 8 hours, it ends when nothing plays, and the user can swipe it away. A
    /// relaunch after that used to come back with the button off and no lyrics on the Lock
    /// Screen or the CarPlay dashboard until it was tapped again.
    var liveActivityOn = false {
        didSet {
            UserDefaults.standard.set(liveActivityOn, forKey: Self.liveActivityKey)
            liveActivity.setEnabled(liveActivityOn)
            updateLiveness()
        }
    }
    private static let liveActivityKey = "liveActivityOn"

    /// The Live Activities switch iOS has for each app. While it is off iOS refuses every
    /// activity, and the button above looks on with nothing on the Lock Screen or the CarPlay
    /// dashboard: a whole day in the car on 13 Dec 2026. The phone screen says so.
    private(set) var activitiesAllowed = true
    @ObservationIgnored private var activitiesAllowedUpdates: Task<Void, Never>?

    private func setActivitiesAllowed(_ allowed: Bool) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LyricarActivitiesOff") {
            activitiesAllowed = false
            return
        }
        #endif
        guard allowed != activitiesAllowed else { return }
        activitiesAllowed = allowed
        Diagnostics.record("ACTIVITY \(allowed ? "allowed" : "off") in iOS Settings", keepAlive: keepAlive.isRunning)
        if allowed { liveActivity.restoreIfNeeded() }
    }

    /// Keep polling in the background while music plays, so the Live Activity and
    /// widgets follow pauses, seeks and skips. On by default: sync is the product.
    var backgroundSync = UserDefaults.standard.object(forKey: "backgroundSync") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(backgroundSync, forKey: "backgroundSync")
            updateLiveness()
        }
    }

    /// The selected style. Shared through the App Group so the widget extension and
    /// Live Activity read the same value; observers re-render CarPlay.
    /// The style sheet lives here, not in a view: the root view is rebuilt on every style change.
    var showStylePicker = false
    var theme: LyricTheme = .current {
        didSet {
            guard theme != oldValue else { return }
            LyricTheme.current = theme
            liveActivity.refresh()
            widgets.refresh()
            themeObservers.values.forEach { $0(theme) }
        }
    }
    @ObservationIgnored private var themeObservers: [UUID: (LyricTheme) -> Void] = [:]

    @discardableResult
    func observeTheme(_ handler: @escaping (LyricTheme) -> Void) -> UUID {
        let id = UUID()
        themeObservers[id] = handler
        return id
    }

    func removeThemeObserver(_ id: UUID) { themeObservers[id] = nil }

    @ObservationIgnored private var restoreTask: Task<Void, Never>?

    /// Runs a widget or Live Activity button press to completion, even when iOS launched
    /// the app in the background just for it: wait for the session, learn the current
    /// state if this process has none yet, then send and await the command. iOS refreshes
    /// the widget that was pressed by itself when this returns.
    func handle(_ action: PlaybackAction) async {
        await restoreTask?.value
        guard engine.isConnected else {
            syncLog.notice("INTENT \(action.rawValue) dropped: not connected")
            return
        }
        // Asleep, the engine's state can be hours old: ask before choosing play or pause.
        if engine.track == nil || isAwake != true { await engine.pollOnce() }
        let command: PlayerCommand
        switch action {
        case .playPause: command = engine.isPlaying ? .pause : .play
        case .next: command = .next
        case .previous: command = .previous
        }
        syncLog.notice("INTENT \(action.rawValue) -> \(String(describing: command))")
        await engine.send(command)
    }

    /// The Show Lyrics action: the lyrics on the Lock Screen and the CarPlay dashboard without
    /// opening the app, for an automation that runs when the phone connects to CarPlay. iOS does
    /// not open an app on a locked phone, and starts a Live Activity from the background only
    /// while the action runs, so the card goes up first, waiting for a song if there is none.
    /// Location and the keep-alive follow, because the card alone does not keep the app running.
    func showLyrics() async throws {
        let began = Date()
        await restoreTask?.value
        Diagnostics.record("INTENT show lyrics connected=\(isConnected) awake=\(isAwake == true) activity=\(liveActivity.isShowing)",
                           keepAlive: keepAlive.isRunning)
        guard isConnected else { throw ShowLyricsError.signedOut }
        setActivitiesAllowed(liveActivity.areActivitiesAllowed)
        guard activitiesAllowed else { throw ShowLyricsError.activitiesOff }
        engine.forgetOldSong()
        do {
            try liveActivity.start()
        } catch {
            throw ShowLyricsError.refused(error.localizedDescription)
        }
        liveness.lyricsRequested(at: Date())
        liveActivityOn = true
        // iOS may suspend the app as soon as the action returns, and gives it about 30 s: hold it
        // until Spotify answers and the silence plays. While a car connects that takes a while:
        // the audio failed four times in ten seconds on 13 Dec 2026.
        while Date().timeIntervalSince(began) < 20, !Task.isCancelled,
              !(keepAlive.isRunning && engine.answeredAt.map { $0 > began } == true) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        Diagnostics.record("INTENT show lyrics done activity=\(liveActivity.isShowing) \(location.status)",
                           keepAlive: keepAlive.isRunning)
    }

    /// False until the phone scene says it is in front. A background launch (a widget button,
    /// a relaunch by Core Location) may never get a scene, and starting as "in front" kept such
    /// a process working at full speed for as long as it lived.
    @ObservationIgnored private var phoneActive = false
    @ObservationIgnored private var carPlayConnected = false

    func setPhoneActive(_ active: Bool) {
        phoneActive = active
        if active {
            setActivitiesAllowed(liveActivity.areActivitiesAllowed)
            // Ask Spotify before requesting a Live Activity: after a sleep the engine's state can
            // be hours old, and a new activity would show that stale line until the next poll.
            Task {
                await engine.pollOnce()
                // In front the app may start a Live Activity; recreate one the system ended.
                liveActivity.restoreIfNeeded()
            }
        }
        updateLiveness()
    }

    func setCarPlayConnected(_ connected: Bool) {
        carPlayConnected = connected
        updateLiveness()
    }

    /// Core Location relaunched the app in the background for the session it had when it was
    /// closed (AppDelegate): sleep until the app is opened.
    func holdUntilForeground() {
        liveness.holdUntilForeground()
        Diagnostics.record("LIVENESS relaunched for location, asleep until the app is opened", keepAlive: keepAlive.isRunning)
        updateLiveness()
    }

    /// One place decides how hard to work (LivenessPolicy): fast polling while a screen shows
    /// lyrics, the keep-alive and location while the app is in use, nothing ten minutes after.
    @ObservationIgnored private var liveness = LivenessPolicy()
    @ObservationIgnored private var isAwake: Bool?
    @ObservationIgnored private var livenessCheck: Task<Void, Never>?

    private func updateLiveness() {
        let audio = AVAudioSession.sharedInstance()
        var signals = LivenessPolicy.Signals()
        signals.isConnected = isConnected
        signals.phoneActive = phoneActive
        signals.carPlayConnected = carPlayConnected
        signals.carAudioRoute = audio.currentRoute.outputs.contains { $0.portType == .carAudio }
        // Both flags followed Spotify playing on the phone in the device logs of 6 and 7 Dec
        // 2026, and stayed false while it played on a computer.
        signals.phoneAudioPlaying = audio.isOtherAudioPlaying || audio.secondaryAudioShouldBeSilencedHint
        signals.spotifyPlaying = engine.isPlaying
        signals.spotifyDeviceType = engine.playbackDeviceType
        signals.liveActivityOn = liveActivityOn
        signals.backgroundSync = backgroundSync
        #if DEBUG
        // The Simulator's car has no audio route.
        if ProcessInfo.processInfo.arguments.contains("-LyricarInCar") { signals.carAudioRoute = true }
        #endif
        let decision = liveness.evaluate(signals, at: Date())
        liveActivity.isInCar = signals.carPlayConnected || signals.carAudioRoute
        widgets.isInCar = liveActivity.isInCar

        engine.isForeground = decision.isForeground
        engine.pollsFast = decision.pollsFast
        let wasAwake = isAwake
        isAwake = decision.awake
        if decision.awake != wasAwake, isConnected {
            Diagnostics.record("LIVENESS \(decision.awake ? "awake" : "asleep") \(describe(signals))", keepAlive: keepAlive.isRunning)
        }
        if decision.awake {
            engine.start()
        } else {
            engine.stop()
            // A frozen line must not outlive the music on the Lock Screen and the dashboard; the
            // next time the app is in front, or the Show Lyrics action runs, a new activity goes
            // up. Not at launch before the session is restored, which would end one still in use.
            if wasAwake == true || liveness.isHeldUntilForeground { liveActivity.endUntilForeground() }
        }
        // The keep-alive starts while the app is in front, so it is already playing when the
        // screen locks: iOS may refuse to start audio from the background.
        decision.keepAlive ? keepAlive.start() : keepAlive.stop()
        // The keep-alive alone keeps the engine polling, but iOS refuses Live Activity updates
        // from a process that is only playing background media. A location session next to it
        // gets them through (LocationKeepAlive).
        decision.location ? location.start(showingActivity: liveActivity.isShowing) : location.stop()
        // Nothing else notices the ten minutes passing; without this check the keep-alive
        // would run until the battery is empty.
        if decision.keepAlive, livenessCheck == nil {
            livenessCheck = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    self?.updateLiveness()
                }
            }
        } else if !decision.keepAlive {
            livenessCheck?.cancel()
            livenessCheck = nil
        }
    }

    private func describe(_ signals: LivenessPolicy.Signals) -> String {
        "phone=\(signals.phoneActive) carPlay=\(signals.carPlayConnected) carAudio=\(signals.carAudioRoute) "
            + "spotify=\(signals.spotifyPlaying ? "playing" : "stopped") device=\(signals.spotifyDeviceType ?? "-") "
            + "otherAudio=\(signals.phoneAudioPlaying)"
    }

    @ObservationIgnored private var lifecycleObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastLifecycleEvent: (label: String, at: Date)?

    /// Lifecycle and lock events in the diagnostics log, each with the audio state, so a
    /// device run shows what the keep-alive looked like when the screen locked.
    private func observeLifecycle() {
        let events: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "background"),
            (UIApplication.willEnterForegroundNotification, "foreground"),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, "locking"),
            (UIApplication.protectedDataDidBecomeAvailableNotification, "unlocked"),
        ]
        lifecycleObservers = events.map { name, label in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // iOS posts the unlock twice within a millisecond; one line is enough.
                    let now = Date()
                    if let last = self.lastLifecycleEvent, last.label == label, now.timeIntervalSince(last.at) < 1 { return }
                    self.lastLifecycleEvent = (label, now)
                    Diagnostics.record("APP \(label) \(self.keepAlive.status) \(self.location.status)", keepAlive: self.keepAlive.isRunning)
                }
            }
        }
        // The car's audio route and the phone's own audio feed the liveness decision: react
        // when they change instead of at the next minute's check.
        let session = AVAudioSession.sharedInstance()
        let audioEvents = [AVAudioSession.routeChangeNotification, AVAudioSession.silenceSecondaryAudioHintNotification]
        lifecycleObservers += audioEvents.map { name in
            NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateLiveness() }
            }
        }
    }

    private init() {
        liveActivity = LiveActivityController(engine: engine)
        widgets = WidgetBridge(engine: engine)
        // The saved button, or an activity that survived the last process (a build from before
        // the button was saved).
        liveActivityOn = UserDefaults.standard.bool(forKey: Self.liveActivityKey) || liveActivity.isEnabled
        // Under @Observable the assignment above already ran the didSet (self is fully initialized
        // by then, so it goes through the generated setter). Do not depend on that: save the choice
        // and re-attach the activity here too; setEnabled ignores a repeat. With no activity left,
        // the first push in the foreground requests a new one.
        if liveActivityOn {
            UserDefaults.standard.set(true, forKey: Self.liveActivityKey)
            liveActivity.setEnabled(true)
        }

        engine.observe { [weak self] change in
            if change == .playState || change == .track { self?.updateLiveness() }
        }
        // One diagnostic line per poll result (line changes are too frequent to matter).
        engine.onPoll = { [weak self] summary in
            Diagnostics.record(summary, keepAlive: self?.keepAlive.isRunning ?? false)
        }
        keepAlive.onEvent = { [weak self] event in
            Diagnostics.record(event, keepAlive: self?.keepAlive.isRunning ?? false)
        }
        location.onEvent = { [weak self] event in
            Diagnostics.record(event, keepAlive: self?.keepAlive.isRunning ?? false)
        }
        liveActivity.onEvent = { [weak self] event in
            Diagnostics.record(event, keepAlive: self?.keepAlive.isRunning ?? false)
        }
        widgets.onEvent = { [weak self] event in
            Diagnostics.record(event, keepAlive: self?.keepAlive.isRunning ?? false)
        }
        setActivitiesAllowed(liveActivity.areActivitiesAllowed)
        activitiesAllowedUpdates = Task { [weak self] in
            for await allowed in ActivityAuthorizationInfo().activityEnablementUpdates {
                self?.setActivitiesAllowed(allowed)
            }
        }
        observeLifecycle()

        let clientID = (Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String) ?? ""
        if !clientID.isEmpty, !clientID.hasPrefix("$(") {
            auth = SpotifyAuth(clientID: clientID)
        }
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-LyricarTheme"), arguments.indices.contains(flag + 1),
           let forced = LyricTheme(rawValue: arguments[flag + 1]) {
            theme = forced
            LyricTheme.current = forced
        }
        if arguments.contains("-LyricarStylePicker") { showStylePicker = true }
        LoopbackSelfTest.runIfRequested()
        StyleGallery.runIfRequested()
        if arguments.contains("-LyricarKeepAliveStress") { keepAlive.stress(cycles: 200) }
        #endif
        restoreTask = Task { await restore() }
    }

    private func restore() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LyricarStickyDemo") {
            UserDefaults.standard.set(true, forKey: "LyricarStickyDemo")
        }
        if DemoSource.isRequested || UserDefaults.standard.bool(forKey: "LyricarStickyDemo") {
            engine.connect(DemoSource())
            isConnected = true
            connectionNote = DemoSource.playsSong ? "Demo clock, invented demo song" : "Demo clock, real LRCLIB lyrics"
            if ProcessInfo.processInfo.arguments.contains("-LyricarLiveActivity") { liveActivityOn = true }
            return
        }
        #endif
        if let auth, await auth.isSignedIn {
            connect(with: auth, note: nil)
            return
        }
        #if DEBUG && targetEnvironment(simulator)
        if HostTokenProvider.isAvailable {
            connect(with: HostTokenProvider(), note: "Simulator: using the host Spotify token")
        }
        #endif
    }

    /// True when signed in with a session that lacks the playback-control permission.
    private(set) var needsReconnectForControls = false

    func connect(with tokens: AccessTokenProvider, note: String?) {
        if let auth = tokens as? SpotifyAuth {
            Task { needsReconnectForControls = !(await auth.canControlPlayback) }
        }
        engine.connect(SpotifyClient(tokens: tokens))
        isConnected = true
        connectionNote = note
        updateLiveness()
    }

    func signOut() async {
        await auth?.signOut()
        engine.signOut()
        liveActivityOn = false
        isConnected = false
        connectionNote = nil
        updateLiveness()
    }
}
