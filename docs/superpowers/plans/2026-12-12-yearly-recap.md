# Yearly Recap Implementation Plan

**Goal:** From December 6 to 31, your year in music as full-screen cards with
your songs playing under them.

**Architecture:** `StatsRepository.year` shares the profile's counting. Pure code
turns a year into eight cards and their songs. `RecapMusic` fetches previews and
plays them on its own `CrossfadeBackend`, away from `PlayerService`, so nothing
is queued, counted or reported. `RecapPage` is a top-level route.

**Tech Stack:** Flutter, Riverpod, drift, just_audio. No new dependency, no
migration.

**Spec:** docs/superpowers/specs/2026-12-12-yearly-recap-design.md

**Execution:** inline, in the session that wrote it.

## Global Constraints

- December 6 to 31 inclusive, local time; at least 30 minutes heard this year.
- Eight cards of 8 s; a 10 s limit on the loading screen.
- 80,000 listens in under 500 ms. Nothing is fetched before the recap opens.
- Previews never reach the queue, the stats, YouTube, Discord or friends.

## Review Focus

- Closing while songs are still being fetched: fetches end, the copies go, and
  your music comes back.
- Skipping quickly through cards: only the last card's song ends up playing.
- A song deleted from the library, or one YouTube refuses: another one plays.
- One song or one artist in the whole year: every card still has something.
- Another route to playback during the recap: it goes silent, and closing it
  doesn't touch that playback.

### Task 1: The year's numbers

**Files:** `lib/stats/stats_models.dart`, `lib/stats/stats_repository.dart`;
test `test/stats/year_stats_test.dart`.

**Produces:** `Future<YearStats> year(int year)`, `Future<Duration>
heardIn(int year)`; `YearStats {year, total, songCount, artistCount, firstListen,
months, busiest, topSongs, topArtists}`; `BusyTime {start, isDay, heard, topSong}`.

- [x] Year edges in local time, counts, months, busiest month or day, ranking as
  `period`, 80,000 listens under 500 ms.

### Task 2: Cards and season

**Files:** `lib/recap/recap_cards.dart`, `lib/recap/recap_providers.dart`; test
`test/recap/recap_cards_test.dart`.

**Produces:** `RecapCardKind`, `RecapCard {kind, trackId, artworkRef}`,
`List<RecapCard> recapCards(YearStats)`, `bool isRecapSeason(DateTime)`,
`recapReadyProvider`.

- [x] The spec's table of songs, and what happens with fewer of them.

### Task 3: The music

**Files:** `lib/recap/preview_fetcher.dart`, `lib/recap/recap_music.dart`; tests
beside them in `test/recap/`.

**Produces:** `fetchPreview(UrlSource, File, {cancelled})`; `RecapMusic` with
`prepare`, `show(int)`, `pause`, `resume`, `setMuted`, `close`.

- [x] Fetch in ranges (YouTube slows whole-file requests), at most 15 MB; every
  Review Focus line above that is about music.

### Task 4: The page and the ways in

**Files:** `lib/ui/recap/recap_page.dart`, `recap_card_view.dart`,
`recap_banner.dart`; modify `wave_background.dart` (`CoverWaves`), `router.dart`,
`home_page.dart`, `profile_page.dart`, `main.dart`; tests in `test/ui/recap/`.

- [x] Moving by itself, tap, keys, hold, close; Reduce animations; hidden app;
  banner only in season; then the whole suite, and a look at rendered cards.
