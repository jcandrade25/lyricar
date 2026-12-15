import Foundation
import LyricsKit
import WidgetKit

/// Hands this song and the next ones to the widget extension. The widget schedules its own entries
/// per line and per song, so it only needs a refresh when the music does something its timeline does
/// not know: a skip, a pause, a seek, new songs at the end. Never per line.
@MainActor
final class WidgetBridge {
    private let engine: LyricsEngine
    private var reloads = WidgetReloads()
    private var pendingReload: Task<Void, Never>?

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
    /// for one when `WidgetReloads` says so. `force`: the user pressed a widget button or changed
    /// the style.
    func publish(force: Bool = false) {
        pendingReload?.cancel()
        pendingReload = nil
        let now = Date()
        // Nothing plays: the widgets stay on the line they reached.
        guard let snapshot = engine.snapshot(now: now) ?? LyricsSnapshot.load()?.paused(at: now) else { return }
        snapshot.save()
        let due = force ? now : reloads.plan(snapshot, findingLyrics: engine.status == .loadingLyrics, at: now)
        guard let due else { return }
        guard due <= now else {
            pendingReload = Task { [weak self] in
                try? await Task.sleep(for: .seconds(due.timeIntervalSinceNow))
                guard !Task.isCancelled else { return }
                self?.publish()
            }
            return
        }
        reloads.asked(for: snapshot, at: now)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
