// Dev-only probe for SON-58: does every playlist card on the signed-out
// YouTube Music Home open? Run by hand with the real network; never imported
// by lib/ or by tests:
//
//   flutter test tool/home_playlists_probe.dart
//
// It fetches Home and up to three continuation pages, then opens each
// playlist and album card once, one second apart, and prints which fail and
// why. Output holds only ids, titles of public cards and failure messages.
// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/core/result.dart';
import 'package:songies/data/database.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/innertube/innertube_client.dart';
import 'package:songies/innertube/transport.dart';
import 'package:songies/innertube/ytm_models.dart';
import 'package:songies/innertube/ytm_service.dart';

void main() {
  test('home playlists open (real network)', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final ytm = YtmService(
      InnertubeClient(HttpInnertubeTransport(), SettingsRepository(db)),
    );
    final cards = <(String shelf, Object item)>[];
    String? token;
    for (var page = 0; page < 4; page++) {
      final res = await ytm.home(continuation: token);
      if (res is Err<YtmHome>) {
        print('HOME page $page FAILED: ${res.failure.message}');
        break;
      }
      final home = (res as Ok<YtmHome>).value;
      for (final s in home.shelves) {
        print('shelf "${s.title}": ${s.items.length} items '
            '(${s.items.map((i) => i.runtimeType).toSet().join(', ')})');
        for (final i in s.items) {
          if (i is YtmPlaylist || i is YtmAlbum) cards.add((s.title, i));
        }
      }
      token = home.continuation;
      if (token == null) break;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    print('\n${cards.length} playlist/album cards\n');
    var failed = 0;
    for (final (shelf, item) in cards) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final String id;
      final String title;
      final Result<Object> res;
      if (item is YtmPlaylist) {
        id = item.browseId;
        title = item.title;
        res = await ytm.playlist(id);
      } else {
        item as YtmAlbum;
        id = item.browseId;
        title = item.title;
        res = await ytm.album(id);
      }
      switch (res) {
        case Ok(:final value):
          final n = value is YtmPlaylistPage
              ? value.tracks.length
              : (value as YtmAlbumPage).tracks.length;
          print('ok    $id ($shelf / $title): $n tracks');
          if (n == 0) failed++;
        case Err(:final failure):
          failed++;
          print('FAIL  $id ($shelf / $title): ${failure.kind} '
              '${failure.message}');
      }
    }
    print('\n$failed of ${cards.length} failed or empty');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
