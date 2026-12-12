# Snow in the player (SON-70)

A small change. Around Christmas, snow falls in the full-window player for as
long as it is open: a seasonal touch that comes and goes by itself.

## What it does

- **Where:** only the full-window player, on phone and desktop. Not the rest of
  the app, the mini player or the watch.
- **Phone, Player tab:** the snow falls in front of everything, cover included.
- **Phone, Lyrics and Queue tabs:** it falls behind the text. Swiping between
  the tabs fades it from front to back along with the finger; the flakes
  themselves carry on falling.
- **Desktop:** always behind the cover, text and buttons, fullscreen included.
- **When:** December 1 to January 6, by the device's date, every year. It falls
  whether the music plays or is paused.
- **Setting:** Settings → Appearance → *Snow in the player*, under Moving player
  background. On by default, per device, shown only in the season.
- **Reduce animations** (the setting or the system's) means no snow, and the
  switch says so.
- **Look:** about 100 soft round flakes in three sizes; small ones are fainter
  and slower. They sway a little. White on dark themes, a soft blue-grey on
  light ones, so they can be seen on both.

## Constraints

- It never takes taps, drags or swipes.
- Lyrics stay readable: flakes are see-through, and fainter behind text.
- Power (SON-30): 30 frames a second, only the snow is redrawn, and nothing runs
  while the app is hidden or the player is closed, or out of season.

## Not included

Snow elsewhere in the app, snow piling up, other holidays, an amount slider.

## Approaches

- **Drawn flakes, behind or in front by tab** (picked): cheap, and each place
  gets what suits it. On a phone the flakes pass over the title and buttons too.
- **The same place everywhere:** simpler, but behind hides it on a phone's cover
  and in front gets in the way of the lyrics.
- **In the waves' shader:** the densest snow, at the highest GPU cost, and none
  where shaders don't load.

## Builder's calls

The Queue tab follows Lyrics (it is a list to read). The dates, the number of
flakes and the colours are ours to tune after seeing it on a real phone and PC.
