# Player waves and fullscreen (SON-59), multi-select (SON-62)

Approved in conversation on 2026-12-03. Two independent changes, a branch each.

## SON-59: the player's background and fullscreen

**Why:** the player's background was a still, blurred cover under the theme's
colours. It should take its colours from the cover only, and move. The desktop
app should also go truly fullscreen from the player.

- **Colours:** five, picked from the cover. No theme tint. Only a layer that
  keeps the text readable lies on top: dark under light text, light under dark
  text, and no stronger than the cover needs.
- **Waves:** large, soft and slow, drawn by a shader at about 30 frames a
  second. They blend into the next song's colours.
- **Still** while the music is paused, the app is off screen, Reduce animations
  is on, or the setting is off. Then no frames are drawn for them.
- **Setting:** Settings → Appearance → *Moving player background*, per device,
  on by default. Off keeps the cover's colours, standing still. (The user asked
  for it because of the battery.)
- **No cover** (or an unreadable one): the theme's background, as before. The
  theme's blur switch now matters only there.
- **Fullscreen** (Windows and Linux): a button in the player's top bar, and F11.
  Esc, F11, the button or leaving the player ends it. The window buttons hide
  meanwhile.
- Waves on phones too; fullscreen on desktop only.

**Approaches:** a fragment shader (picked), or drifting copies of the blurred
cover. The copies need no shader but re-blur the whole window every frame.

## SON-62: multi-select on desktop

**Why:** add, queue or remove many songs at once, as in Spotify.

- **Where:** playlist pages, Favorites included. Search results: later, if asked.
- **Selecting:** Ctrl+click toggles a row, Shift+click selects from the last
  one, Ctrl+A selects the rows shown. Esc, the bar's ✕ or a plain click clears
  it; a plain click still plays.
- **Actions** in a bar at the bottom of the list, and on right-click of a
  selected song: Add to queue, Add to playlist, Download, Remove. They take the
  songs in the order shown.
- **Remove** takes all of them out at once with one Undo. Not on followed
  playlists.
- A right-click on a song outside the selection opens that song's own menu.
- Desktop only: touch keeps its long-press menu and swipes.

**Approaches:** the page holds the selection (picked), or an app-wide selection
service, worth it only once several pages share it.
