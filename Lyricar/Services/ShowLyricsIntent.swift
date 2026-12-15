import AppIntents

/// "Show Lyrics" in the Shortcuts app. Made for the automation that runs when the phone connects
/// to CarPlay: an automation cannot open an app on a locked phone, but it can run this.
///
/// `LiveActivityIntent` makes iOS run it in the app's process, launched in the background if
/// needed, and accept a new Live Activity from there. `AudioPlaybackIntent` is for the silent
/// keep-alive that starts with it.
struct ShowLyricsIntent: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Show Lyrics"
    static let description = IntentDescription(
        "Shows the lyrics on the Lock Screen and the CarPlay dashboard without opening Lyricar.")
    /// The phone is usually locked when it connects to the car.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.showLyrics()
        return .result()
    }
}

/// Shortcuts shows these as the reason the action failed.
enum ShowLyricsError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    case activitiesOff
    case refused(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Open Lyricar and connect Spotify first."
        case .activitiesOff: "Live Activities are off for Lyricar. Turn them on in Settings, Apps, Lyricar."
        case .refused(let reason): "iOS did not start the Live Activity: \(reason)"
        }
    }
}
