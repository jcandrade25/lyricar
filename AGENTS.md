# AGENTS.md

Guide for coding agents (and humans) working on Lyricar, an iOS 26 app that shows line-synced
lyrics for whatever is playing on your Spotify, on the iPhone, the Lock Screen, the Dynamic
Island, widgets and CarPlay.

## Read first

- `README.md` explains what the app does, how sync works and every measured fix behind it
  (the "Staying in sync" table). Read it before touching the engine.
- `CONTRIBUTING.md` has the setup, the code style and the commit message format.
- `ROADMAP.md` lists what comes next and the limits that are known today.

## Build and test

Requires Xcode 26 with an iOS 26 Simulator and XcodeGen (`brew install xcodegen`).

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig   # or scripts/setup.sh
xcodegen generate                                        # Lyricar.xcodeproj is generated, never committed
cd Packages/LyricsKit && swift test && cd ../..          # unit tests, macOS, no Simulator
xcodebuild -project Lyricar.xcodeproj -scheme Lyricar \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -configuration Debug CODE_SIGNING_ALLOWED=NO build     # the app build, as CI runs it
```

| Check | What it proves |
|---|---|
| `swift test` in `Packages/LyricsKit` | parser, clock, line lookup, widget timeline, Spotify decoding, LRCLIB fallback, sync precision, background recovery, when to sleep, the demo song |
| `xcodebuild ... build` | the app, the widget extension and CarPlay compile for the Simulator |
| `xcodebuild test ... -only-testing:LyricarUITests` | CarPlay, widget and widget-button tours with screenshots; needs CarPlay and External Displays on in the Simulator, a German Simulator for `WidgetTourTests`, and `scripts/sign-simulator-build.sh` for the button tests |
| `scripts/carplay-dashboard.sh` | the Live Activity comes up on the dashboard of a simulated car and follows the song while the phone is locked, and goes on when Lyricar is closed; look at its pictures after any change to the card |
| `scripts/pull-diagnostics.sh` | on a real iPhone: poll gaps while locked and every keep-alive event |
| `scripts/check_liveactivity_log.py capture.txt` | on a real iPhone: iOS accepted every Live Activity update in a system log captured while locked (none refused as "only playing background media") |

CI (`.github/workflows/ci.yml`) runs the first two on every push and pull request.
`.github/workflows/carplay.yml` runs the simulated car when the card, a style or the check itself
changes. The UI tours and the device diagnostics are manual.

Launch arguments for Debug builds (the app reads them inside `#if DEBUG`, so Release ignores
them):

- `-LyricarDemo`: a fake playback clock instead of Spotify; lyrics come from LRCLIB.
- `-LyricarDemoSong`: with `-LyricarDemo`, an invented song with lyrics written for this
  project, served offline (`DemoSong` in LyricsKit). Use it for every screenshot or video that
  gets published. `-LyricarDemoStart <seconds>` sets where the song starts, and
  `-LyricarDemoSilence <seconds>` how long nothing plays before it does.
- `-LyricarTheme <raw value>` forces a style; the raw values are the `LyricTheme` cases in
  `Shared/LyricTheme.swift`.
- `-LyricarStylePicker` opens the style sheet at launch.
- `-LyricarLiveActivity` starts the Live Activity at launch, `-LyricarInCar` acts as if the phone's
  audio went through a car, `-LyricarActivitiesOff` as if iOS had Live Activities off for the app,
  and `-LyricarRenderGallery` renders every style and widget size to `Documents/gallery`.

`-lyricMode Karaoke|Focus|Verse` picks the phone view. It is a plain UserDefaults key
(`@AppStorage` in `NowPlayingView`), so it works in every build, Release included.

## Layout

```
Lyricar/LyricarApp.swift  app entry; registers the playback command handler at launch
Lyricar/Services          AppModel (the one engine), Spotify PKCE sign-in and loopback redirect,
                          silent-audio keep-alive, Live Activity, the Show Lyrics action,
                          widget bridge, diagnostics, demo source, style gallery
Lyricar/UI                SwiftUI phone screens: connect, now playing, Karaoke, Focus, Verse
Lyricar/CarPlay           CarPlay scene and its four templates: Karaoke, Focus, Stage, Track
LyricarWidgets            widget extension: the widgets and the Live Activity
Shared                    compiled into app and extension: LyricTheme (the fourteen styles),
                          widget and activity views, playback intents, Barlow fonts
Packages/LyricsKit        engine, playback clock, Spotify and LRCLIB clients, LRC parser,
                          widget snapshot, demo song; unit tests (Swift Testing)
LyricarUITests            Simulator tours (XCTest)
scripts                   setup, device install, diagnostics, signing helpers
landing                   static site for lyricar.adatepe.dev
```

## Rules that keep the app correct

- **One engine per process.** `AppModel.shared.engine` feeds the phone scene, the CarPlay scene,
  the Live Activity and the widget snapshot. A second engine means two clocks that disagree.
- **A network failure is never cached as "no lyrics".** `LRCLibClient` throws when every attempt
  failed and returns nil only on a definitive miss. Keep that split.
- **Poll fast only while someone looks.** 1 s while the phone is in front or CarPlay is
  connected (`pollsFast`), 3 s otherwise, and always honor `Retry-After`. 1 s polls behind the
  lock screen earned a 98 minute rate limit on 21 Oct 2026.
- **Audio alone keeps the process up, not the Live Activity.** iOS refuses Live Activity updates
  from a process that is "only playing background media": 67 of 67 refused on a locked iOS 27.2.1
  phone on 6 Dec 2026, while the engine kept polling. `LocationKeepAlive` runs next to the
  keep-alive so the updates count; check a change here with `scripts/check_liveactivity_log.py`.
- **A Live Activity starts only in front or inside a Shortcuts action.** Any other request from
  the background fails, and iOS refuses all of them while its Live Activities switch is off for
  the app. So the activity goes up before there is a song (`ActivityCard.waiting`),
  `LiveActivityController.start()` is for the Show Lyrics action alone, and the phone screen
  says when the switch is off. On 13 Dec 2026 all three went wrong in one day and no drive had
  lyrics on the dashboard. The engine sets its status before it announces a song or its lyrics:
  the activity reads it right then.
- **In a car the Live Activity moves by itself.** iOS publishes 240 updates an hour for an
  activity, then one every 15 s, and an update per line spent that in nineteen minutes on 15 Dec
  2026. So each update carries the next lines with their times (`CardLines`) and `SungLines` shows
  each one at its moment. Of what a card can draw only timers change on their own, which is what
  the `LyricarStep` font is for. iOS lays a timer out one way on a card and another inside the app,
  so after a change to `SungLines` look at the style sheets and also run
  `scripts/carplay-dashboard.sh`: one version came out right in the sheets and empty in the car,
  the next one the other way around. Out of a car every line still gets an update, because the
  always-on display does not run timers by the second, until an hour has had 200 of them: then the
  card moves by itself there too, with an update at most every 15 s, which iOS publishes even past
  the limit. Each line makes the card slower to draw, and iOS ends a drawing that takes ten
  seconds: measure it before raising `CardLines.limit`.
- **Work only while the app is in use.** `LivenessPolicy` in LyricsKit decides: the app in front,
  the phone in a car, Spotify playing on this phone (the device Spotify names and the phone's
  own audio agree; Spotify answers for the whole account), or the Show Lyrics action. Ten minutes after the last of those,
  polling, the keep-alive and location stop and the Live Activity ends. A Live Activity alone and
  music on a computer kept location on for 7 h 21 min on 8 Dec 2026. A relaunch by Core Location
  ends the leftover session and stays asleep until the app is opened, on the phone or on the
  CarPlay screen, or the action runs. After a sleep the engine's state is stale: poll before acting on it.
- **The clock moves on precision, not on recency.** A sample only replaces the current estimate
  when it is more precise, or when its uncertainty cannot explain the difference (a seek).
  `SyncPrecisionTests` holds this to 60 ms.
- **Widgets never wake the app.** A timeline carries one entry per line of this song and the next
  five (up to 300) and asks for a fresh one after the last. In the background iOS runs few reloads,
  and in CarPlay one every five minutes for a widget on screen and one every twenty for the rest.
  What is asked for meanwhile waits for that turn or is dropped, so a reload the widgets can do
  without makes the next one late: `WidgetReloads` decides when to ask, and only a new style goes
  past it. The app donates `FollowSongIntent` right before: the code of iOS 26.1 does not count a
  reload that follows one of the app's intents by a few seconds. The Simulator refuses that donation
  from an app without a team, so it is yet to be seen on an iPhone: `WIDGETS asked` in the
  diagnostics says whether iOS took it, and `chronod` in the system log says `overridden for budget
  exempt reason`. Widget buttons are `AudioPlaybackIntent`s, so iOS runs them in the app even when it
  is terminated, and reloads the widget that was pressed by itself.
- **Styles live in `Shared/LyricTheme.swift`.** A change to a style must hold on every surface:
  run `-LyricarRenderGallery` and look at all fourteen sheets before committing.
- **No third-party lyrics in the source.** Lyrics are fetched from LRCLIB at runtime. Every
  lyric line in the repository was written for this project: the widget placeholder
  (`LyricsSnapshot.placeholder`), the demo song (`DemoSong`, wrapped in `#if DEBUG`) and the
  test fixtures.
- **Published media never shows real song lyrics.** Record and screenshot with
  `-LyricarDemo -LyricarDemoSong`.
- **Never weaken, skip or delete a test to make it pass.** Change a test only when the
  requirement changed, and say why in the commit.
- **No new dependency.** LyricsKit and the app use Apple frameworks only.
- **Secrets stay local.** `Config/Local.xcconfig` and `Config/Secrets.xcconfig` are gitignored;
  `project.yml` is the source of the Xcode project.
- **English everywhere, no emoji, no em dash or en dash.**

## License

Apache License 2.0. See `LICENSE` and `NOTICE`. Contributions are accepted under the same
license.
