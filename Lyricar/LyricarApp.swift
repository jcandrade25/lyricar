import SwiftUI
import UIKit

@main
struct LyricarApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        LyricTheme.cachingEnabled = true
        // Widget and Live Activity buttons can launch the app in the background with no
        // UI; register here so the command always has somewhere to go.
        PlaybackCommandRouter.handler = { action in
            await AppModel.shared.handle(action)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // A location session left by the last process would keep running after the app was
        // closed: end it before anything starts.
        LocationKeepAlive.endLeftoverSession()
        // Deprecated in iOS 26 without a replacement for telling such a launch apart; logged so
        // a device run shows whether iOS still sets it.
        let forLocation = launchOptions?[.location] != nil
        Diagnostics.record("APP launch forLocation=\(forLocation)", keepAlive: false)
        if forLocation {
            // Relaunched in the background only for that session: sleep until opened.
            AppModel.shared.holdUntilForeground()
        }
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if connectingSceneSession.role == .carTemplateApplication {
            let configuration = UISceneConfiguration(name: "CarPlay", sessionRole: connectingSceneSession.role)
            configuration.delegateClass = CarPlaySceneDelegate.self
            return configuration
        }
        // The phone scene stays with SwiftUI.
        return UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
    }
}
