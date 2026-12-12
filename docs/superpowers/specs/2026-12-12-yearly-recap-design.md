# Yearly recap (SON-68)

Every December, Songies shows your year in music as full-screen cards you move
through, like Spotify Wrapped, with your own songs playing under them. It should
feel like an event, not a stats page, and need no work to be ready next year.

## What you see

- **When:** December 6 to December 31, every year, by the device's date. It
  covers January 1 up to the moment it is opened. Open at midnight on New Year's
  Eve, it stays until closed.
- **Where:** a banner at the top of Home and a button on your own profile, both
  gone outside those dates. They also don't show with under 30 minutes heard
  this year.
- **Opening it** covers the whole window, on phone and desktop. A short "Getting
  your 2026 ready" screen fetches the music; after 10 seconds at most it starts
  with whatever is ready.

| Card | Shows | Plays |
|---|---|---|
| 1 Intro | "Your 2026 in music" | your 2nd most-played song |
| 2 Minutes | minutes heard, and that in hours or days | your 3rd |
| 3 Variety | how many different songs and artists | your 4th |
| 4 Busiest month | the month, its minutes, a bar per month | that month's top song |
| 5 Top artists | your top 5, with photos | the top artist's most-played song |
| 6 Top song | number one, big cover, times played | that song |
| 7 Top songs | your top 5, with covers | your 5th |
| 8 Summary | all of it on one card | number one again |

- **Moving:** a card lasts 8 seconds, shown by bars along the top, then the next
  one comes. Tap the right side or press → or Space for the next; the left side
  or ← for the previous. Hold to pause. The last card stays. ✕, Esc and Back
  close it.
- **Look:** each card moves in the colours of the cover of the song it plays,
  with the player's waves. Numbers count up and lists come in one by one. No
  cover: the theme's background. No emoji.
- **Reduce animations:** nothing moves by itself, cards included; taps move them.
- **Short years:** with under three months between the year's first listen and
  now, card 4 is the busiest *day*. If the first listen was after January, the
  intro says since when ("Since October 29").
- **Fewer than five** songs or artists: the lists show what there is.

## The music

- Each card plays its song from about a third of the way in, where the chorus
  tends to be, and fades into the next card's. Cards with the same song in a row
  just play on.
- **Fetched before it starts,** so cards aren't silent: all the songs are copied
  to a temporary folder, the first cards' first. Files on the device are used as
  they are. A song that isn't there in time is streamed; one that can't play is
  replaced by the next most-played song not used yet, and failing that the last
  song plays on.
- The copies are deleted when the recap closes, and at the next start if the app
  was killed.
- **Your own music** pauses when the recap opens. When it closes, it carries on
  if it was playing.
- **Nothing is recorded:** previews don't count as listens, don't reach YouTube
  history, Discord or friends, and don't touch the queue.
- The player's volume applies. A speaker button mutes the recap.
- **No previews** while in a Listen together room (the room's music goes on),
  offline without the files, or on mobile data with Wi-Fi only streaming on.
  The cards work the same without sound.
- A phone call, unplugged headphones or hiding the app pauses card and music. If
  the main player starts playing some other way (a media key, another device),
  the recap goes silent.

## Constraints

- Numbers match the profile: same play rule, same ranking, deleted listens left
  out, all synced devices in. 80,000 listens must take under 500 ms.
- Nothing runs, and nothing is fetched, until the recap is opened.
- Calendar days and months are local ones.

## Not included

Sharing, earlier years, friends' recaps, saving a recap, notifications. Nothing
goes to the server, so no migration.

## Approaches

**Look**
- **Waves in your own covers' colours** (picked by the user): different for
  everyone and every year without a redesign. Plain where covers are missing.
- **Bold poster cards:** the most punch, but the same for all until redrawn.
- **Plain theme cards:** quickest, but a stats page.

**Music** (the user asked for it fetched beforehand; how is our call)
- **A second player over fetched copies** (picked): no gaps, and kept apart from
  the queue and the stats by design. Costs about 4 MB a song while it is open.
- **A second player over streams:** nothing to fetch, but a gap on slow networks.
- **The main player:** replaces the queue and counts previews as listens.

## Left to the builder

Copy beyond the quotes above, type sizes, the cards' exact motion, and how the
copies are downloaded.

Needs a check by ear on a phone and on Windows: tests use fake players.
