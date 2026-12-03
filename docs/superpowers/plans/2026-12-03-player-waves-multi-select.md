# Player waves, fullscreen and multi-select: plan

Spec: `../specs/2026-12-03-player-waves-multi-select-design.md`. Built in one
session; each task is test first and ends in a commit.

## SON-59 (branch `son-59-player-waves`)

1. **Wave colours.** `CoverPalette.waves` (five colours, `lib/theme/cover_palette.dart`);
   a cached palette without them is extracted again. Tests: distinct colours
   found, one-colour cover still gives five, JSON, old cache.
2. **The waves.** `shaders/waves.frag`, `lib/ui/now_playing/wave_background.dart`
   (`WaveBackground`, `waveScrim`, `waveWorstCase`), used by the player's
   `_Background`; setting `kMovingPlayerBackground` and its switch. Tests: moves
   only while playing, on screen, not reduced and switched on; text readable
   over any cover; no cover keeps the old background; the lyrics' dimmed lines.
3. **Fullscreen.** `WindowControls.setFullScreen` / `fullScreenChanges`,
   `fullScreenProvider`, button and keys in `NowPlayingTopBar`. Tests: button,
   F11, Esc, leaving the player, Esc with a menu open, none without a title bar.

## SON-62 (branch `son-62-multi-select`)

4. **Batch edits.** `LibraryRepository.removeEntries` / undo; Add to playlist for
   several songs. Tests: all or nothing, followed playlists refused, one Undo.
5. **Selecting and the bar** in the playlist page. Tests: Ctrl, Shift, Ctrl+A,
   Esc, plain click; selection survives sort and search sensibly and drops rows
   that are gone; each action; phone unaffected.

## Review focus

- Skipping songs fast: the background never flashes the theme's colours between two covers.
- Window closed or player left while fullscreen: the app isn't stuck fullscreen.
- Songs removed elsewhere (sync) while selected: the count and actions ignore them.
- Ctrl+A or Esc while typing in the playlist's search field: the field keeps them.
- The same song twice in a playlist: the copies are selected separately.
