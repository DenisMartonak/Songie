// SON-58: a playlist opened from the signed-in Home (the account's own
// playlists, Liked Music, its personal mixes) loads only when it goes out
// signed in.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/core/result.dart';
import 'package:songies/data/database.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/innertube/innertube_client.dart';
import 'package:songies/innertube/transport.dart';
import 'package:songies/innertube/yt_session.dart';
import 'package:songies/innertube/ytm_models.dart';
import 'package:songies/innertube/ytm_service.dart';
import 'package:songies/providers.dart';

import '../helpers/fake_innertube_transport.dart';
import '../helpers/fake_network_status.dart';
import '../helpers/fake_ytm.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late FakeTransport transport;
  late InnertubeClient client;
  late FakeYtSessionStore store;
  late ProviderContainer c;

  final session = YtSession({'SID': 'SIDSECRET', 'SAPISID': 'SAPISECRET'});
  const id = 'VLPL-hvaaoSDXQJpFhQYRkEjc_Zh4Sd65c-e';

  setUp(() {
    db = testDb();
    final settings = SettingsRepository(db);
    transport = FakeTransport();
    client = InnertubeClient(transport, settings);
    store = FakeYtSessionStore();
    c = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        ytSessionStoreProvider.overrideWithValue(store),
        innertubeClientProvider.overrideWithValue(client),
        networkStatusProvider.overrideWithValue(FakeNetworkStatus()),
      ],
    );
  });
  tearDown(() async {
    c.dispose();
    client.dispose();
    await db.close();
  });

  Future<void> signIn() =>
      c.read(ytAuthProvider.notifier).signIn(session, name: 'N');

  bool authed(FakeRequest r) => r.headers.containsKey('Authorization');

  test(
    'the service sends the session for a playlist and its next page',
    () async {
      final ytm = YtmService(client);
      transport
        ..reply(fixture('browse_playlist'))
        ..reply(fixture('browse_playlist'));
      await ytm.playlist(id, session: session);
      await ytm.playlist(id, continuation: 'TOKEN', session: session);
      expect(transport.requests.map(authed), [true, true]);
    },
  );

  test('signed in: a playlist opens signed in and says so', () async {
    await signIn();
    transport.reply(fixture('browse_playlist'));
    final page = await c.read(ytmPlaylistProvider(id).future);
    expect(page.tracks, isNotEmpty);
    expect(page.signedIn, isTrue);
    expect(authed(transport.requests.single), isTrue);
  });

  test('signed out: a playlist opens signed out', () async {
    transport.reply(fixture('browse_playlist'));
    final page = await c.read(ytmPlaylistProvider(id).future);
    expect(page.signedIn, isFalse);
    expect(authed(transport.requests.single), isFalse);
  });

  for (final status in [401, 403]) {
    test('HTTP $status signed in: opened once more signed out', () async {
      await signIn();
      transport
        ..reply(InnertubeResponse(status, null))
        ..reply(fixture('browse_playlist'));
      final page = await c.read(ytmPlaylistProvider(id).future);
      expect(page.tracks, isNotEmpty);
      expect(page.signedIn, isFalse);
      expect(transport.requests.map(authed), [true, false]);
    });
  }

  test('a failure that is not a refusal is not retried', () async {
    await signIn();
    transport.reply(const InnertubeResponse(500, null));
    await expectLater(
      c.read(ytmPlaylistProvider(id).future),
      throwsA(isA<YtmLoadFailed>()),
    );
    expect(transport.requests.length, 1);
  });

  test('ytmPlaylistMore follows the first page: signed in or not', () async {
    await signIn();
    transport
      ..reply(fixture('browse_playlist'))
      ..reply(fixture('browse_playlist'));
    final first = YtmPlaylistPage(
      const YtmPlaylist(browseId: id, title: 'T'),
      const [],
      'TOKEN',
      signedIn: true,
    );
    final container = c;
    final more = await ytmPlaylistMore(
      container.read(ytmServiceProvider),
      container.read(ytAuthProvider.notifier),
      id,
      first,
      'TOKEN',
    );
    expect(more, isA<Ok<YtmPlaylistPage>>());
    final anonymous = YtmPlaylistPage(first.playlist, const [], 'TOKEN');
    await ytmPlaylistMore(
      container.read(ytmServiceProvider),
      container.read(ytAuthProvider.notifier),
      id,
      anonymous,
      'TOKEN',
    );
    expect(transport.requests.map(authed), [true, false]);
  });
}
