# Crossfade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Revised 2026-12-08** against the code after 1.9.1 (equalizer, queue remake, Listen together, remote control). See the design's revision section.

**Goal:** Spotify-style crossfade (off by default, 1–12 s) when a song plays to its end, with manual actions cutting the outgoing song and everything else (equalizer, volume, lock screen, stats, play reports) still right.

**Architecture:** A `CrossfadeBackend` implements `AudioBackend` over up to two inner backends and adds `Crossfader.crossfadeTo`. `PlayerService` decides *when* to fade (natural end, conditions met, next stream resolved ahead) and switches its current entry at the fade's start through `_crossfadeInto`, which mirrors the success tail of `_tryStart` (index, `_loaded`, generation, `_reportStarted`). The backend does the *how*. Any other command during a fade cuts the tail first. With crossfade off (or in a room), `PlayerService` never calls `crossfadeTo` and the backend forwards to one player, as today.

**Tech Stack:** Flutter, just_audio (ExoPlayer / media_kit), Riverpod, fake_async.

**Spec:** `docs/superpowers/specs/2026-11-01-crossfade-design.md`.

## Global Constraints

- Setting `kCrossfadeSeconds` (int stored as a string, device-local), `0` = off (default); the UI offers 1–12, default 5 when switched on.
- Fade length = `min(setting, current duration ÷ 3, next duration ÷ 3)`; no fade if that is under 1 s.
- Fades only on a natural end with a following song (queue next, repeat-all wrap). Never on Next/Previous/tap/seek, repeat-one, last song with repeat off, or in a Listen together room.
- Curve: equal-power (outgoing `cos(t·π/2)`, incoming `sin(t·π/2)`), multiplied by the user's volume; volume updates every 50 ms during a fade only (no timer otherwise).
- Manual action mid-fade: outgoing ramps to 0 over 100 ms and stops; the action then applies to the incoming song.
- The incoming song is the current song from the fade's first moment.
- The next song's source is resolved about 2 s before the fade point (the 20 s prefetch normally made it instant). Not resolved by the fade point, or failed: no fade, today's behaviour.
- Crossfade off ⇒ no behaviour change; every existing player test passes unchanged.
- Run tests with `export PATH=$HOME/development/flutter/bin:$PATH`; the two stats "under 500 ms" tests fail only under full-suite load.

---

### Task 1: Fade math

**Files:** Create `lib/player/crossfade.dart`; Test `test/player/crossfade_math_test.dart`

- `Duration? fadeLength(int settingSeconds, Duration current, Duration? next)`: null when off, `next` unknown, or result < 1 s.
- `({double outgoing, double incoming}) fadeGains(double t)`: equal-power.
- `kFadeTick = 50 ms`, `kCutRamp = 100 ms`.
- Tests: `fadeLength(12, 20 s, 180 s)` ≈ 6.667 s; `(5, 200 s, 200 s)` = 5 s; `(0, …)` null; `(5, 2 s, 200 s)` null; `(5, 200 s, null)` null; `fadeGains(0)` = (1, 0); `(1)` = (0, 1); `(0.5)` both ≈ 0.7071.

### Task 2: CrossfadeBackend

**Files:** Create `lib/player/crossfade_backend.dart`; Modify `lib/player/audio_backend.dart` (add `abstract interface class Crossfader`); Test `test/player/crossfade_backend_test.dart`

- `CrossfadeBackend(AudioBackend Function() create, {void Function(AudioBackend)? onReleased})` implements `AudioBackend, Crossfader`. One inner backend at first; the second is made on the first `crossfadeTo` and kept; `releaseIdle()` disposes the idle one (called when crossfade is turned off).
- `crossfadeTo(next, fade)`: idle `setSource(next)`, `setVolume(0)`, `setSpeed(speed)`, `play()`; if any of these throws, the idle one is stopped and the error rethrown with nothing switched. Then `states`/`errors` come from the incoming one at once; ramp both every `kFadeTick` scaled by the user volume; at the end stop the outgoing one.
- `pause()` mid-fade pauses both and freezes the ramp; `play()` resumes both and the ramp continues.
- `setSource`, `seek`, `stop` mid-fade: ramp the outgoing to 0 over `kCutRamp`, stop it, then apply to the incoming (current) one.
- `setVolume(v)` stores the user volume; mid-fade both use `v × gain`. `setSpeed` goes to both.
- Tests with two `FakeAudioBackend`s and `fakeAsync`: gains at 0 / 2.5 / 5 s; states from the incoming one from t=0; pause 2 s + wait 10 s + play ⇒ ends at 15 s; seek at 2 s ⇒ outgoing silent and stopped by 2.1 s, incoming got the seek; user volume 0.5 ⇒ incoming ends at 0.5; no pending timers while not fading; a failing `setSource` on the idle one leaves the current one playing.

### Task 3: Android equalizer on both players

**Files:** Modify `lib/player/equalizer.dart` (`FanOutEqualizerPort`); `lib/main.dart` (wire); Test `test/player/equalizer_test.dart` (extend)

- `FanOutEqualizerPort implements AndroidEqualizerPort`: `bands()` from the first port; `setEnabled` / `setBandGain` go to the first port awaited and to the others without waiting (an effect's bands are known only once its player has loaded). It remembers the last enabled flag and gains; `add(port)` replays them on the new port; `remove(port)`.
- `main.dart`: `CrossfadeBackend(makeBackend, onReleased: …)`; on Android each made backend gets its own `AndroidEqualizer` in its pipeline and its port is added to the fan-out (removed on release). `bindAudioSession` keeps using `JustAudioBackend`'s session streams (they are the app's audio session, not one player's).

### Task 4: PlayerService triggers the fade

**Files:** Modify `lib/player/player_service.dart` (`_onBackendState`, new `_maybeCrossfade`, `_crossfadeInto`); Test `test/player/player_crossfade_test.dart`

- `PlayerService(..., {int Function()? crossfadeSeconds})`, read on each tick; null/0 = off.
- Eligible: backend is a `Crossfader`, playing, loaded, not resolving, repeat not one, a next candidate exists (as `_maybePrefetch` finds it), `fadeLength` non-null.
- About 2 s before the fade point: resolve the next entry once (`_preparedFade = (entry, source)`). At the fade point, if still eligible and the next candidate is the prepared one: `_locked(() => _crossfadeInto(entry, source, fade))`, where `fade = min(fadeLength, duration − position)`.
- `_crossfadeInto`: `crossfadeTo` first (on error: log, keep everything, normal completion follows); then like `_tryStart`'s success: `_wasCompleted = false`, emit index/position 0/duration, `_loadedEntry`, `_generation++`, `_failedStarts = 0`, `_reportStarted`.
- Anything that changes the queue position (next, previous, play, stop, seek) drops `_preparedFade`.
- Tests: setting 5, song 200 s: at 195 s `crossfadeTo(next, 5 s)` once and `state.current` is the next song; repeat-one ⇒ never; last song, repeat off ⇒ never; repeat-all on the last ⇒ fades to the first; `next()` at 190 s ⇒ plain skip; setting 0 ⇒ never; resolve `Err` ⇒ never, the normal flow at the end; the outgoing song's completion is not reported.

### Task 5: Heard time, play reports, settings, rooms

**Files:** Modify `lib/player/player_service.dart` (`fadeTails`), `lib/stats/listen_recorder.dart`, `lib/innertube/play_reporter.dart`, `lib/data/settings_repository.dart` (`kCrossfadeSeconds`), `lib/ui/settings/playback_settings.dart` (switch + slider), `lib/main.dart` (setting + room ⇒ `crossfadeSeconds`; `releaseIdle` when off), `docs/manual-test-checklist.md` (Crossfade section); Tests: listen recorder, play reporter, `test/ui/settings/playback_settings_test.dart`.

- `Stream<({Track track, Duration heard})> PlayerService.fadeTails`: one event when an outgoing song finishes fading or is cut, with the time it played during the fade. `ListenRecorder` and `PlayReporter` add it to that song's heard time.
- Settings → Playback: `Crossfade` switch; when on, a slider 1–12 s labelled with the value.
- In a room (`inRoomProvider`), `crossfadeSeconds` answers 0.
- Full suite: `flutter analyze && flutter test`.
