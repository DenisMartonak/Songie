# Desktop Mini Player Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Songies window shrinks into a mini player (Cover or Slim bar) and grows back with its page untouched.

**Architecture:** `MiniWindow` does the native calls behind an interface. `miniPlayerOpenProvider` holds whether it is open. `MiniPlayerHost`, in `MaterialApp.builder`, keeps the app laid out at its last big size, offstage, while the window is small, and shows `MiniPlayerView` instead.

**Tech Stack:** Flutter, Riverpod, go_router, window_manager, screen_retriever (already transitive, now direct).

**Spec:** docs/superpowers/specs/2026-12-04-miniplayer-design.md

## Global Constraints

- Windows and Linux only: everything is gated by `hasCustomTitleBarProvider`.
- Cover is 240 × 240 (default), Slim bar 360 × 64; fixed sizes.
- Always on top on Windows only; position remembered on Windows only.
- Big window minimum: 900 × 600, lifted only while the mini player is open.
- No tooltips inside the mini window (they don't fit): semantic labels instead.
- Settings are device-local.

## Review Focus

- The native shrink fails: the big window stays usable (Task 1).
- Ctrl+M pressed quickly twice: calls never overlap, the last press wins (Task 1).
- The saved position is on a monitor that is gone: bottom right again (Task 1).
- Returning after scrolling or collapsing the sidebar: both kept (Task 3).
- A room listener opens it: controls off, play on only when held (Task 2).

## Files

- Create `lib/ui/mini_player/mini_window.dart`: style enum, placement, native window.
- Create `lib/ui/mini_player/mini_player_mode.dart`: providers and the open/close notifier.
- Create `lib/ui/mini_player/mini_player_view.dart`: the two styles.
- Create `lib/ui/mini_player/mini_player_host.dart`: swap, keys, popups.
- Create `lib/ui/widgets/hover_slider.dart`: `HoverSlider`, moved out of `player_bar.dart`.
- Create `lib/ui/settings/mini_player_settings.dart`: the setting.
- Modify `lib/app.dart`, `lib/router.dart`, `lib/main.dart`, `lib/ui/shell/player_bar.dart`, `lib/ui/settings/settings_page.dart`, `lib/data/settings_repository.dart`, `pubspec.yaml`.

### Task 1: The window and its mode

**Produces:**
- `enum MiniPlayerStyle { cover, bar }` with `Size size`, `String label`, `static MiniPlayerStyle parse(String?)`
- `Offset miniWindowPosition({required Size size, required Offset? last, required List<Rect> screens, required Rect primary})`
- `abstract class MiniWindow { Future<void> enter(Size size); Future<void> leave(); Future<void> startDragging(); }`
- `miniWindowProvider`, `miniPlayerStyleProvider` (`StreamProvider<MiniPlayerStyle>`), `miniPlayerOpenProvider` (`NotifierProvider<MiniPlayerMode, bool>` with `open()`, `close()`, `toggle()`)
- `kMiniPlayerStyle = 'mini_player_style'`, `kMiniPlayerPosition = 'mini_player_position'`

- [ ] Tests in `test/ui/mini_player/mini_player_mode_test.dart`: position (first time bottom right with a 16 px margin; last kept; last off every screen falls back); style parse (unknown and null give cover); open enters with the style's size; no song or no custom title bar does nothing; a failed enter leaves and ends closed; open then close at once gives `enter, leave` in order and ends closed.
- [ ] Run them, see them fail; implement; see them pass.
- [ ] `WindowManagerMiniWindow.enter`: leave fullscreen and maximized first and wait for the size to settle; remember the bounds; drop the minimum; resize; pin the size with minimum and maximum; on Windows also place it, pin it on top and save its position after each move. It throws if the window never gets small. `leave` undoes it and waits for the window to be big.
- [ ] Commit.

### Task 2: The view

**Consumes:** Task 1. **Produces:** `MiniPlayerView({required MiniPlayerStyle style})`, `HoverSlider` (same parameters as today's `_HoverSlider`).

Keys: `mini.drag`, `mini.controls`, `mini.previous`, `mini.playPause`, `mini.next`, `mini.seek`, `mini.back`, `mini.close`.

- [ ] Tests in `test/ui/mini_player/mini_player_view_test.dart`, for both styles at their real size: at rest the name shows and the controls have opacity 0 and take no clicks; hover shows them; the buttons drive the player; tapping the seek bar's middle seeks to the middle; a drag on the cover calls `startDragging`; a double-click, and Back, close the mode; the X closes the window; a long name and text scale 2 don't overflow; no song shows "Songies"; a listening guest's buttons are off.
- [ ] Fail, implement, pass, commit.

The drag layer lies behind the controls, so its double-tap doesn't delay their clicks.

### Task 3: The host, the button and the keys

**Consumes:** Tasks 1 and 2. **Produces:** `MiniPlayerHost({required Widget child, required PopupTracker? popups, Listenable? navigation})`, `PopupTracker extends NavigatorObserver` (`int open`, `VoidCallback? onOpened`), `buildRouter({navigatorKey, observers})`.

- [ ] Tests in `test/ui/mini_player/mini_player_host_test.dart` over the real router: Ctrl+M shows the mini player and back; a collapsed sidebar and the open page survive; a dialog or a navigation while mini brings the big window back; Ctrl+M does nothing while a dialog is open; the player bar button opens it, is off without a song, and is missing without a custom title bar; Space pauses while mini.
- [ ] Fail, implement, pass, commit.

### Task 4: The setting and the checklist

**Consumes:** `miniPlayerStyleProvider`, `kMiniPlayerStyle`. **Produces:** `MiniPlayerSetting` in `AppearanceSection`.

- [ ] Test in `test/ui/settings/mini_player_settings_test.dart`: Cover is selected at first; picking Slim bar stores `bar`; hidden without a custom title bar.
- [ ] Fail, implement, pass. Add the Windows and KDE Wayland checks to `docs/manual-test-checklist.md`.
- [ ] Analyzer, whole suite, and a Linux build that really opens it; commit.
