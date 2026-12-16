import AppIntents
import LyricsKit
import UIKit
import WidgetKit

/// Nobody runs this one. iOS does not count a widget refresh that comes right after the app used one
/// of its actions, so the app notes this one down before it asks for a refresh from the background.
struct FollowSongIntent: AppIntent {
    static let title: LocalizedStringResource = "Follow the Song"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult { .result() }
}

/// Hands this song and the next ones to the widget extension. The widget schedules its own entries
/// per line and per song, so it only needs a refresh when the music does something its timeline does
/// not know: a skip, a pause, a seek, new songs at the end. Never per line.
@MainActor
final class WidgetBridge {
    private let engine: LyricsEngine
    private var reloads = WidgetReloads()
    private var pendingReload: Task<Void, Never>?
    private var isWaitingToAsk = false
    /// In a car a pause asks for no refresh (`WidgetReloads`), so one may be due on the way out.
    var isInCar = false {
        didSet { if oldValue, !isInCar { publish() } }
    }
    /// One line per refresh, for the diagnostics.
    var onEvent: ((String) -> Void)?

    init(engine: LyricsEngine) {
        self.engine = engine
        engine.observe { [weak self] change in
            switch change {
            case .track, .lyrics, .playState, .upNext: self?.publish()
            case .line, .status: break
            }
        }
    }

    /// Always saves the snapshot, so a refresh that iOS runs late finds the newest one, and asks
    /// for one when `WidgetReloads` says so.
    private func publish() {
        pendingReload?.cancel()
        pendingReload = nil
        let now = Date()
        // Nothing plays: the widgets stay on the line they reached.
        guard let snapshot = engine.snapshot(now: now) ?? LyricsSnapshot.load()?.paused(at: now) else { return }
        snapshot.save()
        guard let due = reloads.plan(snapshot, isGathering: engine.isGathering, isInCar: isInCar, at: now) else { return }
        guard due <= now else {
            pendingReload = Task { [weak self] in
                try? await Task.sleep(for: .seconds(due.timeIntervalSinceNow))
                guard !Task.isCancelled else { return }
                self?.publish()
            }
            return
        }
        reloads.asked(for: snapshot, at: now)
        refresh()
    }

    /// Also for a new style, which the widgets read when they draw. iOS takes the note in hundredths
    /// of a second. Without an answer in one second, the app asks anyway: that refresh counts, and
    /// iOS may run it minutes later.
    func refresh() {
        guard UIApplication.shared.applicationState == .background else {
            return WidgetCenter.shared.reloadAllTimelines()
        }
        isWaitingToAsk = true
        Task {
            do {
                _ = try await FollowSongIntent().donate()
                ask("noted")
            } catch {
                ask("not noted: \(error.localizedDescription)")
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            ask("no answer")
        }
    }

    private func ask(_ note: String) {
        guard isWaitingToAsk else { return }
        isWaitingToAsk = false
        WidgetCenter.shared.reloadAllTimelines()
        onEvent?("WIDGETS asked for a refresh, action \(note)")
    }
}
