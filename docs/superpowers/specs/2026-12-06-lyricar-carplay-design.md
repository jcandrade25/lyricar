# Lyricar on the owner's iPhone without a Mac: design

Date: 2026-12-06. Status: approved by the owner on 2026-12-06. Size: a small change.

## Intent

Show the line-synced lyrics of whatever plays on Spotify on the car's CarPlay screen (the widget
page and the Dashboard Live Activity), and on the Lock Screen and Dynamic Island, for free instead
of a paid subscription app. The owner has an iPhone 18 Pro on iOS 27.2.1, a paid Apple developer
team that is used only through iLoader, a Windows PC and no Mac.

## Goals

- An installable IPA built in the cloud from this fork, with no Mac.
- The widgets and the Live Activity show lyrics, which means the app and the widget extension
  share the App Group that iLoader creates.
- The Spotify client ID and the team ID never land in the repository.

## Non-goals

- App Store or TestFlight distribution.
- The Lyricar CarPlay app (its icon and its four templates): it needs
  `com.apple.developer.carplay-audio`, which Apple grants on request, and the team does not have it.
- Apple Music or YouTube Music.
- Changes to the engine, the styles or the UI.

## Anti-goals

- A build that installs but leaves the widgets empty (an App Group mismatch).
- Spending the account's private macOS Actions minutes: the fork is public, so its runs are free.

## Constraints

- iLoader (isideload) signs every IPA with the team. It appends `.<TEAM_ID>` to the main bundle ID
  and to the ID of each `PlugIns/*.appex`, creates the App Group `group.<main bundle ID>.<TEAM_ID>`,
  assigns it to every App ID, and signs with the entitlements of the downloaded provisioning
  profiles; the IPA's own entitlements are ignored. Read in isideload `sideloader.rs`,
  `application.rs` and `sign.rs` on 2026-12-06.
- Lyricar reads the group name from the `LyricarAppGroup` Info.plist key (`LyricsSnapshot.appGroup`,
  also used by `LyricTheme`) and the client ID from `SpotifyClientID` (`AppModel`).
- Spotify development mode: the owner's account must be added under User Management (5 users at
  most). Redirect URI: `http://127.0.0.1:3000/spotify/callback`.
- The car's display is 7 inches (800x480), reached through a wireless CarPlay adapter. The widget
  page shows one widget at a time there; whether the Dashboard shows the Live Activity at that size
  is untested.

## Approaches

1. **Build this fork (chosen).** Spotify only, and the closest to the paid app: CarPlay widgets, the
   Dashboard Live Activity, fourteen styles, playback buttons. It needs one configuration change.
2. **DriveVerse.** Apple Music and Spotify, but only a Live Activity, no widget. The owner listens
   on Spotify, so it adds nothing.
3. **Write a new app.** Rejected: Lyricar already solved the hard part (sync held to 60 ms).

## Design

- A public fork, `jcandrade25/lyricar`, with `upstream` pointing at `noluyorAbi/lyricar`.
- A new build setting, `LYRICAR_APP_GROUP`, defaulting to `group.$(LYRICAR_BUNDLE_PREFIX).lyricar`
  so nothing changes for anyone who leaves it alone. It feeds the `LyricarAppGroup` key of the app
  and of the widget extension, and the three entitlements files.
- A new manual workflow, `.github/workflows/ipa.yml`, on `macos-26`. It writes
  `Config/Local.xcconfig` with the bundle prefix `io.github.jcandrade25`, `SPOTIFY_CLIENT_ID` from a
  repository secret, and `LYRICAR_APP_GROUP = group.io.github.jcandrade25.lyricar.<TEAM_ID>` with
  the team ID from a second secret. It generates the project, builds Release for `iphoneos` with
  signing off, packs `Payload/Lyricar.app` into `Lyricar.ipa`, checks the Info.plist values and the
  widget extension, and uploads the IPA as an artifact kept for a few days.
- Install: download the artifact, check it again on the PC, then sign and install it with iLoader as
  its own app, not as a LiveContainer guest (widgets do not run there). Its profile lasts as long as
  the team's other apps, about November 2027.
- On the phone: sign in to Spotify in the app. Then Settings, General, CarPlay, the car, Widgets:
  add Lyric Line (or Karaoke, Up Next, Remote) to a stack with Smart Rotate off. The Live Activity
  reaches the Dashboard by itself while music plays.

## Known limits

- One widget at a time on the 7-inch display; the Dashboard Live Activity is untested at 800x480.
- The head unit blocks touch while the car moves, so the Remote widget's buttons do not respond then.
- The silent-audio keep-alive costs some battery.
- Songs missing from LRCLIB show no lyrics.
- The client ID ends up in the IPA's Info.plist. It is a PKCE public client ID, not a secret, and
  development mode limits it to allowlisted accounts. A public repository's artifacts can be
  downloaded by any signed-in GitHub user while they are kept, hence the short retention.

## Left to the builder

- Retention days, step names, and how the check step reports a problem.
