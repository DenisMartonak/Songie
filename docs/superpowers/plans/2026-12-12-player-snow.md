# Snow in the Player Implementation Plan

**Goal:** Snow falls in the full-window player from December 1 to January 6.

**Architecture:** Where a flake is depends only on its number and the time, so
two layers (behind and in front of the page) show the same flakes and can fade
into each other. Waves and snow share one 30 fps clock, so together they still
draw 30 frames a second.

**Tech Stack:** Flutter `CustomPainter`, Riverpod. No new dependency.

**Spec:** docs/superpowers/specs/2026-12-12-player-snow-design.md

**Execution:** inline, in the session that wrote it.

## Global Constraints

- December 1 to January 6 inclusive, by the device's local date.
- 30 frames a second; nothing runs when hidden, closed, off or out of season.
- Never takes taps, drags or swipes. No snow under Reduce animations.

## Review Focus

- The app stays open into December 1 or past January 6: the next time the
  player opens, the date is read again.
- Switching the snow off or resizing to desktop keeps the page's state.
- The window is resized: flakes don't jump to other places.
- Tests run in December behave as in July: the harness is out of season.
- The setting can't be read: the snow falls (its default), nothing breaks.

### Task 1: One clock for the player's decoration

**Files:** create `lib/ui/motion/frame_clock.dart`; modify
`lib/ui/now_playing/wave_background.dart`; test `test/ui/motion/frame_clock_test.dart`.

**Produces:** `FrameClock extends ChangeNotifier` with `static const Duration
frame` (33 ms), `bool get running`, and the shared `decorationClock`.

- [x] Test: runs only while it has listeners; two listeners hear the same tick.
- [x] Implement; the waves listen to it instead of their own timer.
- [x] The wave tests still pass.

### Task 2: The snow and its setting

**Files:** create `lib/ui/now_playing/player_snow.dart`; modify
`lib/data/settings_repository.dart` (`kPlayerSnow = 'player_snow'`),
`now_playing_page.dart`, `settings_page.dart`, `test/helpers/ui_harness.dart`;
test `test/ui/now_playing/player_snow_test.dart`.

**Produces:** `bool isSnowSeason(DateTime)`, `snowSeasonProvider` (auto-dispose),
`playerSnowSettingProvider`, `PlayerSnow({required Widget background, required
Widget child, PageController? pages})`, `SnowPainter`.

- [x] Tests: the season's edges; phone in front on Player and behind on Lyrics
  and Queue, part of each mid-swipe; desktop behind; falls while paused; none
  when off, out of season or with reduced motion; still while hidden; taps pass
  through; the switch shows only in season.
- [x] Implement, then the full test suite and analyzer.
