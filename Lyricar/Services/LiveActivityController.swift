import ActivityKit
import Foundation
import LyricsKit
import UIKit

/// Mirrors the engine into one Live Activity. The activity shows on the Lock Screen,
/// in the Dynamic Island and, through its `.small` supplemental family, on CarPlay.
///
/// iOS lets the app start one only while it is in front or while an action the user ran is
/// running (`start()`), never later when the music starts. So one goes up before there is a
/// song, waiting for it (`ActivityCard`).
@MainActor
final class LiveActivityController {
    private let engine: LyricsEngine
    private var activity: Activity<LyricActivityAttributes>? {
        didSet { if activity?.id != oldValue?.id { watchState() } }
    }
    private var observer: UUID?
    private var stateTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?
    private var landingCheck: Task<Void, Never>?
    private var updatesLand: Bool?
    private var lastFailure: String?
    private(set) var isEnabled = false

    /// One line per state change, for the on-device diagnostics log.
    var onEvent: ((String) -> Void)?

    init(engine: LyricsEngine) {
        self.engine = engine
        // Adopt an activity that survived an app relaunch.
        activity = Activity<LyricActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
        isEnabled = activity != nil
        watchState()
    }

    /// The system ends an activity after 8 hours, and the user can swipe it away. Updates
    /// to it then go nowhere; forget it, so the next foreground push requests a new one.
    private func watchState() {
        stateTask?.cancel()
        updatesLand = nil
        guard let activity else { return }
        stateTask = Task { [weak self] in
            for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
                guard let self, self.activity?.id == activity.id else { return }
                self.activity = nil
                self.report("ACTIVITY \(state == .ended ? "ended by iOS" : "dismissed")")
                return
            }
        }
    }

    var areActivitiesAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Asked of the activity itself: the news that iOS ended it can arrive after this process
    /// wakes up, and an action must not update an activity that is gone.
    var isShowing: Bool { activity.map { $0.activityState == .active || $0.activityState == .stale } ?? false }

    /// Safe to call again with the same value. A launch with the button saved turns it on twice
    /// (AppModel's didSet runs inside its @Observable init, then the explicit call there), and a
    /// second engine observer sent every update twice, a few milliseconds apart.
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled {
            if observer == nil {
                observer = engine.observe { [weak self] change in
                    guard change != .status, change != .upNext else { return }
                    self?.push()
                }
            }
            push()
        } else {
            if let observer { engine.removeObserver(observer) }
            observer = nil
            end(reason: "button off")
        }
    }

    /// Re-sends the current state, for example after a style change.
    func refresh() { push() }

    /// On entering the foreground: request a new activity if iOS ended the last one.
    func restoreIfNeeded() {
        guard isEnabled, !isShowing else { return }
        push()
    }

    /// For the Show Lyrics action: an activity on screen when this returns, even with the app
    /// closed and the phone locked. Only while the action runs does iOS accept the request from
    /// the background, so it does not wait for Spotify. The button is the caller's to turn on.
    func start() throws {
        guard !isShowing else { return }
        do {
            try request()
        } catch {
            report("ACTIVITY request from the action failed: \(error)")
            throw error
        }
    }

    private func push() {
        guard isEnabled else { return }
        if isShowing, let activity {
            guard let content = content(for: engine.activityCard(isShowing: true)) else { return }
            // One update at a time, in order: concurrent updates may land out of order and
            // leave an older line on screen.
            let previous = updateTask
            updateTask = Task { [weak self] in
                await previous?.value
                await activity.update(content)
                self?.checkLanding(of: content.state, on: activity)
            }
        } else if engine.isConnected, areActivitiesAllowed, UIApplication.shared.applicationState != .background {
            // Requests from the background always fail; the next foreground push retries.
            do {
                try request()
            } catch {
                // Every line of the song tries again: one line in the log per reason.
                let failure = "\(error)"
                if failure != lastFailure { report("ACTIVITY request failed: \(failure)") }
                lastFailure = failure
            }
        }
    }

    private func request() throws {
        let card = engine.activityCard(isShowing: false)
        guard let content = content(for: card) else { return }
        activity = try Activity.request(
            attributes: LyricActivityAttributes(sessionStarted: .now),
            content: content,
            pushType: nil
        )
        lastFailure = nil
        report("ACTIVITY requested card=\(card)")
    }

    /// iOS drops an update it refuses without telling the app. What the activity holds a second
    /// later shows whether it took the update: one line in the diagnostics log each time that
    /// changes, next to the app and lock state of that moment.
    private func checkLanding(of state: LyricActivityAttributes.ContentState, on activity: Activity<LyricActivityAttributes>) {
        landingCheck?.cancel()
        landingCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled, self.activity?.id == activity.id else { return }
            let shown = activity.content.state
            let landed = shown.currentLine == state.currentLine && shown.lineNumber == state.lineNumber
                && shown.trackName == state.trackName && shown.isPlaying == state.isPlaying
            guard landed != self.updatesLand else { return }
            self.updatesLand = landed
            self.report("ACTIVITY updates \(landed ? "land" : "do not land")")
        }
    }

    /// The app is going to sleep: end the activity but keep the button on, so the next time
    /// the app is in front, or the Show Lyrics action runs, a new one is requested.
    func endUntilForeground() {
        end(reason: "asleep")
    }

    private func end(reason: String) {
        guard let activity else { return }
        self.activity = nil
        report("ACTIVITY ended, \(reason)")
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private func content(for card: ActivityCard) -> ActivityContent<LyricActivityAttributes.ContentState>? {
        switch card {
        case .keep:
            return nil
        case .waiting:
            return ActivityContent(state: .waiting(theme: .current), staleDate: nil)
        case .song:
            guard let state = songState() else { return nil }
            // Stale once the next line is due, so the system dims a frozen lyric.
            let stale = engine.nextLine.flatMap { next in
                engine.trackStartDate()?.addingTimeInterval(Double(next.startMs) / 1000 + 2)
            }
            return ActivityContent(state: state, staleDate: engine.isPlaying ? stale : nil)
        }
    }

    private func songState() -> LyricActivityAttributes.ContentState? {
        guard let track = engine.track else { return nil }
        let start = engine.trackStartDate() ?? .now
        let position = engine.positionMs() ?? 0
        let current: String = {
            switch engine.status {
            case .loadingLyrics: return "Finding lyrics"
            case .noLyrics: return "No lyrics for this one"
            default:
                if engine.document?.syncType == .unsynced { return "Lyrics not synced" }
                return engine.currentLine?.displayText ?? "\u{266A}"
            }
        }()
        return LyricActivityAttributes.ContentState(
            trackName: track.name,
            artist: track.artistLine,
            currentLine: current,
            nextLine: engine.nextLine?.displayText,
            lineNumber: (engine.currentIndex ?? -1) + 1,
            lineCount: engine.document?.lines.count ?? 0,
            isPlaying: engine.isPlaying,
            trackStart: start,
            trackEnd: start.addingTimeInterval(Double(track.durationMs) / 1000),
            pausedFraction: track.durationMs > 0 ? Double(position) / Double(track.durationMs) : 0,
            themeRaw: LyricTheme.current.rawValue
        )
    }

    private func report(_ line: String) { onEvent?(line) }
}
