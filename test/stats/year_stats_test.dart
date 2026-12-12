import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/data/database.dart';
import 'package:songies/stats/stats_models.dart';
import 'package:songies/stats/stats_repository.dart';

import '../helpers/test_db.dart';

var _seq = 0;

ListensCompanion _listen(
  DateTime at, {
  String track = 't1',
  int minutes = 3,
  bool counted = true,
  String artist = 'Artist',
  bool deleted = false,
}) {
  _seq++;
  return ListensCompanion.insert(
    id: 'l$_seq',
    clock: '${_seq.toString().padLeft(13, '0')}-00000-dev',
    originDevice: 'dev',
    localSeq: _seq,
    deleted: Value(deleted),
    trackId: track,
    startedAt: at,
    heardMs: minutes * 60000,
    counted: counted,
    mainArtist: artist,
    titleSnapshot: 'Title $track',
    artistSnapshot: artist,
    artworkRef: Value('art-$track'),
  );
}

void main() {
  late AppDatabase db;
  setUp(() => db = testDb());
  tearDown(() => db.close());

  StatsRepository repo(DateTime now, {Duration offset = Duration.zero}) =>
      StatsRepository(db, now: () => now, toLocal: (u) => u.add(offset));
  Future<void> insert(List<ListensCompanion> rows) =>
      db.batch((b) => b.insertAll(db.listens, rows));
  final dec12 = DateTime.utc(2026, 12, 12, 18);

  test('covers January 1 to now, in local time', () async {
    await insert([
      // One hour ahead of UTC: the first is 2025 there, the second 2026.
      _listen(DateTime.utc(2025, 12, 31, 22, 59), minutes: 100),
      _listen(DateTime.utc(2025, 12, 31, 23), minutes: 1),
      _listen(DateTime.utc(2026, 12, 12, 17), minutes: 2),
      _listen(DateTime.utc(2026, 12, 12, 16), minutes: 50, deleted: true),
    ]);
    final r = repo(dec12, offset: const Duration(hours: 1));
    final y = await r.year(2026);
    expect(y.total, const Duration(minutes: 3));
    expect(await r.heardIn(2026), const Duration(minutes: 3));
    expect(y.firstListen, DateTime(2026));
    expect(y.months.length, 12);
    expect(y.months.first.heard, const Duration(minutes: 1));
    expect(y.months.last.heard, const Duration(minutes: 2));
  });

  test('a past year is whole, and next year starts afresh', () async {
    await insert([
      _listen(DateTime.utc(2026, 3, 5), minutes: 10),
      _listen(DateTime.utc(2027, 2, 5), minutes: 4),
    ]);
    final r = repo(DateTime.utc(2027, 12, 6));
    expect((await r.year(2026)).total, const Duration(minutes: 10));
    expect((await r.year(2026)).months.length, 12);
    expect((await r.year(2027)).total, const Duration(minutes: 4));
  });

  test('counts different songs and artists that were played', () async {
    await insert([
      _listen(dec12, track: 'a', artist: 'One'),
      _listen(dec12, track: 'a', artist: 'one'),
      _listen(dec12, track: 'b', artist: 'Two'),
      // Skipped: its minutes count, the song doesn't.
      _listen(dec12, track: 'c', artist: 'Three', counted: false),
    ]);
    final y = await repo(dec12).year(2026);
    expect((y.songCount, y.artistCount), (2, 2));
    expect(y.total, const Duration(minutes: 12));
    expect([for (final s in y.topSongs) s.trackId], ['a', 'b']);
    expect([for (final a in y.topArtists) a.name], ['one', 'Two']);
  });

  test('ranks as the profile does', () async {
    await insert([
      for (var t = 0; t < 12; t++)
        for (var n = 0; n <= t % 5; n++)
          _listen(dec12, track: 's$t', artist: 'A${t % 4}', minutes: 1 + t),
    ]);
    final r = repo(dec12);
    final y = await r.year(2026);
    final p = await r.period(StatsPeriod.year);
    List<Object?> songs(List<SongStat> l) => [
      for (final s in l) (s.trackId, s.plays, s.heard, s.artworkRef),
    ];
    List<Object?> artists(List<ArtistStat> l) => [
      for (final a in l) (a.name, a.plays, a.heard, a.sampleTrackId),
    ];
    expect(songs(y.topSongs), songs(p.topSongs));
    expect(artists(y.topArtists), artists(p.topArtists));
  });

  group('busiest', () {
    test('is a month, with its own top song', () async {
      await insert([
        _listen(DateTime.utc(2026, 2, 1), track: 'a', minutes: 9),
        _listen(DateTime.utc(2026, 5, 3), track: 'b', minutes: 6),
        _listen(DateTime.utc(2026, 5, 20), track: 'b', minutes: 6),
        _listen(DateTime.utc(2026, 6, 1), track: 'a', minutes: 9),
      ]);
      final b = (await repo(dec12).year(2026)).busiest!;
      expect((b.isDay, b.start), (false, DateTime(2026, 5)));
      expect(b.heard, const Duration(minutes: 12));
      expect(b.topSong!.trackId, 'b');
    });

    test('is a day with under three months of listening', () async {
      await insert([
        _listen(DateTime.utc(2026, 10, 29), track: 'a', minutes: 5),
        _listen(DateTime.utc(2026, 11, 2, 9), track: 'b', minutes: 4),
        _listen(DateTime.utc(2026, 11, 2, 20), track: 'b', minutes: 4),
      ]);
      final y = await repo(dec12).year(2026);
      expect(y.firstListen, DateTime(2026, 10, 29));
      expect(
        (y.busiest!.isDay, y.busiest!.start),
        (true, DateTime(2026, 11, 2)),
      );
      expect(y.busiest!.topSong!.trackId, 'b');
    });

    test('of equals is the earliest; nothing played has no top song', () async {
      await insert([
        _listen(DateTime.utc(2026, 11, 1), counted: false),
        _listen(DateTime.utc(2026, 11, 2)),
      ]);
      final b = (await repo(dec12).year(2026)).busiest!;
      expect(b.start, DateTime(2026, 11));
      expect(b.topSong, isNull);
    });
  });

  test('an empty year', () async {
    final y = await repo(dec12).year(2026);
    expect(y.total, Duration.zero);
    expect(y.firstListen, isNull);
    expect(y.busiest, isNull);
    expect(y.topSongs, isEmpty);
    expect(await repo(dec12).heardIn(2026), Duration.zero);
  });

  test('80,000 listens answer in under 1.5 s', () async {
    await insert([
      for (var i = 0; i < 80000; i++)
        _listen(
          DateTime.utc(2026).add(Duration(minutes: i * 6)),
          track: 't${i % 3000}',
          artist: 'Artist ${i % 400}',
        ),
    ]);
    final r = repo(dec12);
    await r.year(2026);
    var best = 1 << 30;
    for (var i = 0; i < 3; i++) {
      final sw = Stopwatch()..start();
      await r.year(2026);
      best = math.min(best, sw.elapsedMilliseconds);
    }
    // Roomy: a busy build machine must not fail a release over this.
    expect(best, lessThan(1500));
  });
}
