import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/providers.dart';
import 'package:songies/recap/recap_cards.dart';
import 'package:songies/recap/recap_providers.dart';
import 'package:songies/stats/stats_models.dart';

SongStat _song(String id) => SongStat(
  trackId: id,
  title: id,
  artist: 'A',
  mainArtist: 'A',
  artworkRef: 'art-$id',
  plays: 1,
  heard: const Duration(minutes: 3),
);

YearStats _year({
  int songs = 10,
  String? busy = 'busy',
  String? artist = 'fan',
}) => YearStats(
  year: 2026,
  total: const Duration(hours: 10),
  songCount: songs,
  artistCount: 1,
  firstListen: DateTime(2026),
  months: const [],
  busiest: BusyTime(
    start: DateTime(2026, 5),
    isDay: false,
    heard: const Duration(hours: 1),
    topSong: busy == null ? null : _song(busy),
  ),
  topSongs: [for (var i = 1; i <= songs; i++) _song('s$i')],
  topArtists: [
    if (artist != null)
      ArtistStat(
        name: 'A',
        plays: 1,
        heard: const Duration(hours: 1),
        sampleTrackId: artist,
        artworkRef: 'art-$artist',
      ),
  ],
);

void main() {
  List<String?> tracks(YearStats y) => [
    for (final c in recapCards(y)) c.trackId,
  ];

  test('each card has the song the design gives it', () {
    final cards = recapCards(_year());
    expect([for (final c in cards) c.kind], RecapCardKind.values);
    expect(tracks(_year()), [
      's2', 's3', 's4', 'busy', 'fan', 's1', 's5', 's1', //
    ]);
    expect(cards.first.artworkRef, 'art-s2');
    expect(cards[4].artworkRef, 'art-fan');
  });

  test('with few songs every card still has one', () {
    expect(tracks(_year(songs: 1, busy: null)), [
      's1', 's1', 's1', 's1', 'fan', 's1', 's1', 's1', //
    ]);
    expect(tracks(_year(songs: 2)), [
      's2', 's1', 's2', 'busy', 'fan', 's1', 's1', 's1', //
    ]);
  });

  test('cards with nothing to show are left out', () {
    List<RecapCardKind> kinds(YearStats y) => [
      for (final c in recapCards(y)) c.kind,
    ];
    expect(kinds(_year(artist: null)), [
      for (final k in RecapCardKind.values)
        if (k != RecapCardKind.topArtists) k,
    ]);
    expect(kinds(_year(songs: 0, busy: null, artist: null)), [
      RecapCardKind.intro,
      RecapCardKind.minutes,
      RecapCardKind.busiest,
      RecapCardKind.summary,
    ]);
  });

  test('the season is December 6 to 31, every year', () {
    for (final (date, on) in [
      (DateTime(2026, 12, 5, 23, 59), false),
      (DateTime(2026, 12, 6), true),
      (DateTime(2026, 12, 31, 23, 59), true),
      (DateTime(2027), false),
      (DateTime(2027, 12, 6), true),
      (DateTime(2027, 11, 20), false),
    ]) {
      expect(isRecapSeason(date), on, reason: '$date');
    }
  });

  test('it is offered from 30 minutes of listening on', () async {
    for (final (date, minutes, ready) in [
      (DateTime(2026, 12, 12), 30, true),
      (DateTime(2026, 12, 12), 29, false),
      (DateTime(2026, 11, 12), 500, false),
    ]) {
      final container = ProviderContainer(
        overrides: [
          nowProvider.overrideWithValue(() => date),
          heardInYearProvider.overrideWith(
            (ref, year) async => Duration(minutes: minutes),
          ),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(recapReadyProvider.future, (_, _) {});
      expect(await sub.read(), ready, reason: '$date, $minutes min');
    }
  });
}
