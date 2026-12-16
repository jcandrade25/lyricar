<!--
  Rules that keep this file useful:
    1. Write for the person deciding whether to upgrade, not for the person who
       wrote the commit.
    2. Every user visible change gets a line under Unreleased at the time it is
       merged. Reconstructing it at release time always misses something.
    3. Never edit a released section. It is a record.
    4. Keep the link definitions at the bottom in step with the versions.

  Release checklist:
    1. Rename Unreleased to the new version with today's date.
    2. Add a fresh empty Unreleased above it.
    3. Update the link definitions at the bottom.
    4. Bump MARKETING_VERSION in project.yml.
    5. Commit, tag "vX.Y.Z", push the tag, and publish a GitHub release.
-->

# Changelog

All notable changes to Lyricar are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- A Shortcuts action, Show Lyrics, that puts the lyrics on the Lock Screen and
  the CarPlay dashboard without opening Lyricar, with the phone locked too. Use
  it in an automation that runs when CarPlay connects, in place of opening the
  app: iOS does not open an app on a locked phone, so that one did nothing
  whenever the phone was locked.
- The Live Activity now starts before the music, as "Waiting for Spotify", and
  changes to the lyrics when a song plays. Before, opening Lyricar first and
  the music later meant no lyrics on the Lock Screen or the dashboard for the
  whole trip, because iOS does not let an app start a Live Activity later, from
  the background.
- A notice on the main screen while iOS has Live Activities off for Lyricar,
  with a shortcut to Settings. The Live Activity button looked on and nothing
  showed anywhere.
- Six new styles: Aurora (the playing cover blurred behind the lyrics), Stage (a
  karaoke bar with the sung part filling in neon), Amber, Paper, Sunset and
  Glacier. There are now fourteen, on the phone, widgets, the Live Activity and
  CarPlay.
- The line being sung now fills in as the voice moves through it, in Karaoke
  and Focus, in every style. LRC only times whole lines, so the fill is paced
  by the line length and finishes at the next line.
- A style browser: "Browse styles" in the menu opens a sheet of live cards and
  applies a style as you tap it, without closing.

### Fixed

- Widgets showed an earlier song for minutes after the song changed: in the
  background iOS refreshes them when it sees fit, and in CarPlay once every
  five minutes. They now carry the next five songs of the Spotify queue (a song
  on repeat, five times), with their lyrics, and change song by themselves, and
  Lyricar asks for a refresh only when they cannot do without. A skip, a pause
  or a seek still needs one. Lyricar now asks for it in a way that iOS 26 should
  run right away; if it does not, turn on WidgetKit Developer Mode under
  Settings, Developer.
- A song could start without its lyrics while they were looked up. Those of the
  next five songs are now looked up ahead of time.
- After about twenty minutes of music the lyrics on the CarPlay dashboard fell
  behind: iOS publishes 240 updates an hour for a Live Activity and then one
  every 15 seconds. In a car the card now gets the next lines ahead of time
  and changes to each one by itself, so a song takes four or five updates.
  Elsewhere it does the same when an hour is about to use them up.
- Long lines came out cut on the CarPlay dashboard. The card now shows the line
  being sung whole, and leaves out the song's name, then the next line, when
  they do not fit under it.
- On a song without lyrics the Live Activity said "Finding lyrics" until the
  song ended; it now says there are none. When the music ended it kept the last
  line on screen; it now waits for the next song.
- Lyricar drained the battery. With the Live Activity on, or while Spotify
  played on another device such as a computer, it kept running in the
  background with location on all day, and closing it did not stop it. It now
  works only while it is in use (in front, in the car, or while Spotify plays
  on this phone) and goes to sleep ten minutes after, ending the Live Activity
  and location until you open it again or run the Show Lyrics action.
- The Live Activity on the Lock Screen, in the Dynamic Island and on the
  CarPlay dashboard kept the line it showed when the app left the screen. iOS
  refuses Live Activity updates from an app that is only playing background
  audio, which is all the silent keep-alive is. While music plays, Lyricar now
  also keeps a low-accuracy location session open, so the updates go through.
  It asks for location permission once ("While Using the App" is enough) and
  never reads or sends the position.
- The Live Activity button turned itself off when iOS closed Lyricar while no
  Live Activity was left (iOS ends one after 8 hours, Lyricar ends it when
  nothing plays, and you can swipe it away). The next launch showed no lyrics
  on the Lock Screen, in the Dynamic Island or on the CarPlay dashboard until
  the button was tapped again. The button is now remembered, and opening
  Lyricar brings the lyrics back on its own.
- The status bar was white on the light styles (Daylight, Panoramic, Paper);
  it now follows the style.

### Changed

- When only the Lock Screen Live Activity shows lyrics, or the app is in the
  background, Lyricar now asks Spotify for the playback position every 3 s.
  Before, a Live Activity counted as a visible screen and polled every second,
  and the background polled every 2 s while playing. On a locked phone that
  earned a 98 minute rate limit from Spotify. Lines still change on time: the
  local clock carries them between polls, and the poll at the end of a track
  still catches the next song. The phone in front and CarPlay keep 1 s polls.

### Added

- The diagnostics log records empty and failed polls, rate limits with their
  Retry-After included, so `scripts/pull-diagnostics.sh` can tell a stalled
  poll loop from nothing playing.
- Debug builds: `-LyricarDemoSong`, together with `-LyricarDemo`, plays an
  invented song with lyrics written for this project, offline. Use it for
  screenshots and recordings.

## [0.1.0] - 2026-10-21

First public release.

### Added

- Synced lyrics for the track currently playing on your Spotify account,
  fetched at runtime from LRCLIB.
- iPhone views: karaoke, focus and verse.
- Lock Screen Live Activity and Dynamic Island, advancing with every line.
- Home Screen and Lock Screen widgets: Lyric Line, Verse, Up Next and Remote.
- CarPlay templates: Karaoke, Focus, Stage and Track. Running CarPlay on a real
  device needs Apple's CarPlay entitlement; the Simulator works without it.
- Eight styles, chosen app-wide or per widget.
- Playback controls (previous, play and pause, next) and tap-to-seek on a
  lyric line. Both need Spotify Premium.
- Per-track sync nudge for lyrics that run early or late, remembered per track.

[Unreleased]: https://github.com/noluyorAbi/lyricar/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/noluyorAbi/lyricar/releases/tag/v0.1.0
