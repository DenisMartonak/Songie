# Desktop mini player (SON-61)

**Why:** see and control what's playing from a small window while doing
something else. Windows and Linux only; phones keep their mini player.

## What the user decided

- Two styles, picked from mockups: **Cover** (240 × 240, the cover fills the
  window with the name on it) and **Slim bar** (360 × 64, small cover and name).
  The style is chosen in Settings.
- At rest only the cover and the song's name show. While the mouse is over it:
  previous, play/pause, next, and a progress bar to seek with.
- It can be dragged anywhere.
- Windows: always on top. Linux: not needed.

## Proposed, for the user to correct

- **Opening:** a button in the player bar, and Ctrl+M. Off while nothing plays.
- **Going back:** on hover, a "Back to Songies" button; also Ctrl+M or a
  double-click. The window gets its old size back, maximized if it was, and the
  page is as it was left.
- **Closing:** the X on hover quits Songies, as the big window's X does.
- **Setting:** Settings → Appearance → *Mini player*: Cover (default) or Slim
  bar. Per device, desktop only.
- **Size** is fixed for each style.
- **Position:** Windows opens it bottom right the first time, then where it was
  last, if that is still on a screen. On Wayland apps can't place themselves, so
  it stays where the system puts it until dragged.
- **Starting:** Songies always starts as the big window.
- **Questions:** a dialog that needs an answer (an update, the runtime for
  age-restricted songs) brings the big window back. Short notices don't show in
  the mini player.
- **Nothing left to play:** it shows the Songies name and the window buttons.
- **Other devices and rooms:** it shows and controls what the player bar does,
  with the same limits for guests in a room.
- **Colours** come from the theme. Reduce animations makes the hover instant.

## Not included

Artist, lyrics, queue or volume in the mini player; both windows at once;
resizing it; always on top on Linux; the Card and Tile mockups.

## Approaches

- **The one window shrinks and grows back** (picked): playback and pages carry
  on, with no new dependency. The big window isn't there meanwhile.
- **A second window:** both at once, but it runs a second copy of the app that
  has to be kept in sync.
- **A native window per system:** everything built twice.

## Left to the builder

How the pages are kept while hidden (they must not be laid out at the mini
size, nor animate), the order of the window calls, and the icons. The order
matters: the 900 × 600 minimum goes before shrinking and comes back after
growing, and a maximized window is restored first.

Needs a check by hand on Windows and on KDE Wayland: tests can't see the real
window.
