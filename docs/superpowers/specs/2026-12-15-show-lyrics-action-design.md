# Show Lyrics, a Shortcuts action that needs no open app: design

Date: 2026-12-15. Status: approved by the owner on 2026-12-15. Size: a small change.

## Intent

The lyrics come up on the CarPlay dashboard on their own when the phone connects to the car, with
the phone locked in a pocket and the music not yet playing.

## What went wrong

On 2026-12-13 no drive showed lyrics on the dashboard. The phone's own system log and Lyricar's
diagnostics log gave three reasons:

1. iOS had Live Activities switched off for Lyricar: off in all six permission lists iOS logged
   that day, on for the other seven apps. Lyricar's button still looked on and said nothing.
2. The owner's automation opened Lyricar when CarPlay connected. iOS does not open an app on a
   locked phone: two of the day's connections did nothing.
3. Lyricar asked for the activity only once it had a song. Opened before the music it asked later,
   from the background, where iOS refuses.

## Approaches

1. **A Live Activity intent (chosen).** iOS runs it in the app's process in the background, phone
   locked, and accepts a new activity while it runs.
2. **Open the app from the automation, as before.** Needs an unlocked phone.
3. **Start the activity by push (`pushToStartToken`).** Needs a server and a push key. The owner
   wants neither for one phone.

## Design

- `ShowLyricsIntent` calls `AppModel.showLyrics()`: session, permission check, activity, then the
  wake rules, the silent audio and the location session. It returns once Spotify has answered and
  the audio plays, or after 20 s, because iOS may suspend the app when the action returns and the
  first audio starts fail while a car connects (four failures in ten seconds on 2026-12-13).
- A song Spotify named over a minute ago is dropped first. After hours asleep the new card would
  otherwise change from "Waiting for Spotify" to a song from the last trip until Spotify answers.
- `ActivityCard` in LyricsKit decides what the activity shows: the song, "Waiting for Spotify", or
  what it already shows.
- Location may start behind a Live Activity, which iOS counts as use of the app (WWDC23 session
  10180). Without it iOS refuses every update from the background
  (`2026-12-06-live-activity-background-location-design.md`).
- Asking for the lyrics counts as use: ten minutes awake for the music to start.
- The phone screen says when Live Activities are off in iOS Settings, with a way there.
- The engine sets its status before it announces a song or its lyrics. The activity read the old
  status and kept "Finding lyrics" through a whole song without lyrics.

## To prove on the phone

None of the sources read covers a locked phone, so each is logged in `diagnostics.log`:

- `ACTIVITY requested` after `INTENT show lyrics` with `protectedData=locked`.
- `LOCATION started behind the Live Activity`, then `LOCATION first fix`.
- The line on the Lock Screen keeps changing, and iOS's own log says it permitted the updates
  (`scripts/check_liveactivity_log.py`).
