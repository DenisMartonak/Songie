import 'package:flutter_test/flutter_test.dart';
import 'package:songies/data/database.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/innertube/ytm_models.dart';
import 'package:songies/stats/song_matches.dart';

import '../helpers/test_db.dart';

YtmSong yt(String id, String title, [List<String> artists = const []]) =>
    YtmSong(
      videoId: id,
      title: title,
      artists: [for (final a in artists) YtmArtistRef(name: a)],
      thumbnailUrl: 'cover-$id',
    );

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  final queries = <String>[];
  var results = <String, List<YtmSong>>{};
  Object? error;

  SongMatches make() => SongMatches(
    settings: settings,
    search: (q) async {
      queries.add(q);
      if (error case final e?) throw e;
      return results[q] ?? const [];
    },
  );

  setUp(() {
    db = testDb();
    settings = SettingsRepository(db);
    queries.clear();
    results = {};
    error = null;
  });
  tearDown(() => db.close());

  test('looseKey folds case, accents and punctuation', () {
    expect(looseKey('DJ.ILHAM'), looseKey('dj ilham'));
    expect(looseKey('Do ráno'), 'dorano');
  });

  test('finds the song whose title and artist match', () async {
    results['Do ráno Kali'] = [
      yt('a', 'Do rána', ['Someone']),
      yt('b', 'Do ráno', ['Kali', 'Peter Pann']),
    ];
    final m = make();
    final found = await m.find('Do ráno', 'Kali');
    expect(found, (videoId: 'b', coverUrl: 'cover-b'));
    expect(m.of('Do ráno', 'Kali'), found);
  });

  test('a known artist must match', () async {
    results['Do ráno Kali'] = [
      yt('a', 'Do ráno', ['Someone']),
    ];
    expect(await make().find('Do ráno', 'Kali'), isNull);
  });

  test('without an artist the first matching title wins', () async {
    results['Dj Mix It'] = [
      yt('x', 'Other'),
      yt('y', 'DJ Mix It (Remix)', ['Z']),
    ];
    expect((await make().find('Dj Mix It', ''))?.videoId, 'y');
  });

  test('kept across instances', () async {
    results['T A'] = [
      yt('v', 'T', ['A']),
    ];
    await make().find('T', 'A');
    final again = make();
    await again.load();
    expect(again.of('T', 'A')?.videoId, 'v');
    expect(await again.find('T', 'A'), isNotNull);
    expect(queries, ['T A']);
  });

  test('concurrent finds share one search', () async {
    results['T A'] = [
      yt('v', 'T', ['A']),
    ];
    final m = make();
    await Future.wait([m.find('T', 'A'), m.find('T', 'A')]);
    expect(queries, ['T A']);
  });

  test('a miss is asked once per run; a failure again', () async {
    final m = make();
    expect(await m.find('T', 'A'), isNull);
    expect(await m.find('T', 'A'), isNull);
    expect(queries, ['T A']);

    error = Exception('offline');
    expect(await m.find('U', 'B'), isNull);
    error = null;
    results['U B'] = [
      yt('u', 'U', ['B']),
    ];
    expect((await m.find('U', 'B'))?.videoId, 'u');
  });

  test('want announces a found song', () async {
    results['T A'] = [
      yt('v', 'T', ['A']),
    ];
    final m = make();
    var n = 0;
    m.changes.listen((_) => n++);
    await m.want('T', 'A');
    await Future<void>.delayed(Duration.zero);
    expect(n, 1);
  });

  test('searches run one at a time', () async {
    var running = 0;
    var most = 0;
    final m = SongMatches(
      settings: settings,
      search: (q) async {
        most = ++running > most ? running : most;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        running--;
        return const [];
      },
    );
    await Future.wait([m.find('A', ''), m.find('B', ''), m.find('C', '')]);
    expect(most, 1);
  });
}
