import CoreLocation
import UIKit
import os

/// A second background reason next to the silent-audio keep-alive, so iOS accepts Live
/// Activity updates from the background.
///
/// liveactivitiesd refuses every update from a process that is "only playing background
/// media" (seen on iOS 27.2.1, 6 Dec 2026: 67 of 67 background updates refused while the
/// phone was locked, every foreground one accepted). The keep-alive is exactly that, so the
/// Live Activity froze on the Lock Screen and the CarPlay dashboard while the engine kept
/// polling. A low-accuracy location session running at the same time means the process is
/// no longer only playing media, the way navigation and workout apps update theirs.
/// The positions are never read, stored or sent.
///
/// With When In Use permission location starts while the app is in use: in front, or behind a
/// Live Activity, which iOS counts as use (WWDC23 session 10180; locationd marks the app in use
/// for "LiveActivity"). That second way lets the Show Lyrics action start it with the phone
/// locked. Any other start asked for in the background waits for the app to be in front.
@MainActor
final class LocationKeepAlive: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var backgroundSession: CLBackgroundActivitySession?
    private(set) var isRunning = false
    private var wanted = false
    private var showingActivity = false
    /// One line per waiting reason per start, not one per liveness check.
    private var lastWaitReport: String?
    private var sawFirstFix = false
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "lyricar", category: "location")

    /// One line per state change, for the on-device diagnostics log.
    var onEvent: ((String) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        // Cell and Wi-Fi positioning is enough to count as a location session and costs
        // almost no battery; the position itself is never used.
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
        // A paused session is no reason at all: iOS would refuse the updates again at a red light.
        manager.pausesLocationUpdatesAutomatically = false
    }

    var status: String {
        "location=\(isRunning) auth=\(Self.describe(manager.authorizationStatus))"
    }

    /// Core Location relaunches an app that was closed (by the user or by iOS) while a
    /// background session ran, and keeps the session, blue indicator included, when the new
    /// process takes it over. Joining it and invalidating it at once ends it, so closing the
    /// app turns location off. With no session left, this does nothing.
    static func endLeftoverSession() {
        CLBackgroundActivitySession().invalidate()
    }

    /// `showingActivity`: a Live Activity is on screen right now.
    func start(showingActivity: Bool) {
        wanted = true
        self.showingActivity = showingActivity
        let inFront = UIApplication.shared.applicationState != .background
        guard !isRunning else {
            // Started behind the Live Activity: in front, the app can hold a session of its own,
            // which outlives an activity the user swipes away.
            if inFront, backgroundSession == nil { backgroundSession = CLBackgroundActivitySession() }
            return
        }
        switch manager.authorizationStatus {
        case .notDetermined:
            guard inFront else { return wait("LOCATION permission request waits for the foreground") }
            report("LOCATION asking for permission")
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            guard inFront || showingActivity else { return wait("LOCATION start waits for the foreground") }
            begin(inFront: inFront)
        default:
            wait("LOCATION not allowed auth=\(Self.describe(manager.authorizationStatus)), Live Activity updates stop in the background")
        }
    }

    func stop() {
        wanted = false
        lastWaitReport = nil
        guard isRunning else { return }
        end()
        report("LOCATION stopped")
    }

    private func begin(inFront: Bool) {
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        // Keeps a When In Use session alive after the app leaves the foreground. iOS only starts
        // one from there; behind a Live Activity, the activity does the same.
        if inFront { backgroundSession = CLBackgroundActivitySession() }
        manager.startUpdatingLocation()
        isRunning = true
        sawFirstFix = false
        lastWaitReport = nil
        report("LOCATION started\(inFront ? "" : " behind the Live Activity")")
    }

    private func end() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        backgroundSession?.invalidate()
        backgroundSession = nil
        isRunning = false
    }

    private func wait(_ line: String) {
        guard line != lastWaitReport else { return }
        lastWaitReport = line
        report(line)
    }

    // MARK: CLLocationManagerDelegate (called on the main thread, where the manager was made)

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            report("LOCATION permission auth=\(Self.describe(status))")
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                if wanted { start(showingActivity: showingActivity) }
            case .denied, .restricted:
                if isRunning {
                    // Turned off in Settings while running: iOS has already stopped delivering.
                    isRunning = false
                    backgroundSession?.invalidate()
                    backgroundSession = nil
                }
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard !sawFirstFix else { return }
            sawFirstFix = true
            report("LOCATION first fix")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let code = (error as NSError).code
        MainActor.assumeIsolated {
            // kCLErrorLocationUnknown (0) is transient and the session keeps running.
            guard code != CLError.Code.locationUnknown.rawValue else { return }
            report("LOCATION error code=\(code)")
            // Started behind the Live Activity and denied: iOS does not count it as use, or not
            // yet. Stopped, the next liveness check tries again, a minute later at most.
            if code == CLError.Code.denied.rawValue, isRunning, backgroundSession == nil { end() }
        }
    }

    private static func describe(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorizedAlways: return "always"
        case .authorizedWhenInUse: return "whenInUse"
        @unknown default: return "unknown(\(status.rawValue))"
        }
    }

    private func report(_ line: String) {
        log.notice("\(line, privacy: .public)")
        onEvent?(line)
    }
}
