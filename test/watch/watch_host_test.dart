import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/core/result.dart';
import 'package:songies/data/database.dart';
import 'package:songies/library/library_repository.dart';
import 'package:songies/player/audio_backend.dart';
import 'package:songies/player/media_library.dart';
import 'package:songies/player/player_inputs.dart';
import 'package:songies/player/player_service.dart';
import 'package:songies/player/track_resolver.dart';
import 'package:songies/watch/watch_host.dart';
import 'package:songies/watch/watch_link.dart';

import '../helpers/fake_audio_backend.dart';

Track track(String id, {String? title}) => Track(
  id: id,
  clock: '0000000000001-00000-dev',
  originDevice: 'dev',
  deleted: false,
  localSeq: 1,
  source: 'local',
  title: title ?? 'Title $id',
  artist: 'Artist $id',
  durationMs: 180000,
  unavailable: false,
  searchText: '',
);

class _Resolver extends TrackResolver {
  @override
  Future<Result<AudioSourceRef>> resolve(Track t) async =>
      Ok(FileSource('/music/${t.id}.mp3'));
}

class _Library implements MediaLibrary {
  Object? fail;
  List<Track> songs = [track('a'), track('b'), track('c')];

  @override
  Future<List<PlaylistSummary>> playlists() async {
    if (fail case final f?) throw f;
    return [
      PlaylistSummary(
        id: 'p',
        name: 'Mix',
        source: 'local',
        trackCount: songs.length,
        durationMs: 0,
        coverRef: null,
      ),
    ];
  }

  @override
  Future<List<PlaylistTrack>> playlistTracks(String playlistId) async => [
    for (final t in songs)
      PlaylistTrack(
        entryId: 'e${t.id}',
        track: t,
        position: t.id,
        status: 'ok',
        fileMissing: false,
      ),
  ];

  @override
  Future<List<Track>> recentTracks(int n) async => songs.take(n).toList();
}

class _Link implements WatchLink {
  final incoming = StreamController<WatchMessage>.broadcast(sync: true);
  final sent = <(String, Map<String, Object?>)>[];

  @override
  Stream<WatchMessage> get messages => incoming.stream;

  @override
  Future<void> send(String node, String text) async =>
      sent.add((node, jsonDecode(text) as Map<String, Object?>));

  Iterable<Map<String, Object?>> of(String type) => [
    for (final (_, m) in sent)
      if (m['type'] == type) m,
  ];
}

class Rig {
  Rig(this.async) {
    player = PlayerService(backend, _Resolver());
    final inputs = PlayerInputs(player);
    host = WatchHost(
      link: link,
      player: player,
      inputs: inputs,
      browser: MediaBrowser(library, player, inputs),
      now: () => DateTime(2026).add(async.elapsed),
    )..start();
  }

  final FakeAsync async;
  final backend = FakeAudioBackend();
  final link = _Link();
  final library = _Library();
  late final PlayerService player;
  late final WatchHost host;

  void say(Map<String, Object?> m, {String node = 'w', int v = 1}) {
    link.incoming.add((node: node, text: jsonEncode({'v': v, ...m})));
    async.elapse(const Duration(milliseconds: 200));
  }

  List<String> get queue => [for (final t in player.state.queue) t.id];
}

void watchTest(String name, void Function(Rig r) body) => test(name, () {
  fakeAsync((async) {
    final r = Rig(async);
    body(r);
    r.host.dispose();
    r.player.dispose();
    async.flushMicrotasks();
  });
});

void main() {
  watchTest('hello tells what plays, now and as it changes', (r) {
    r.say({'op': 'hello'});
    expect(r.link.of('state').single['loaded'], isFalse);

    r.player.playQueue(r.library.songs);
    r.async.elapse(const Duration(milliseconds: 300));
    final s = r.link.of('state').last;
    expect(s['title'], 'Title a');
    expect(s['artist'], 'Artist a');
    expect(s['playing'], isTrue);
    expect(s['dur'], 180000);

    r.say({'op': 'next'});
    expect(r.link.of('state').last['title'], 'Title b');
  });

  watchTest('ordinary progress is not sent; a seek is', (r) {
    r.player.playQueue(r.library.songs);
    r.say({'op': 'hello'});
    final sent = r.link.sent.length;
    for (var i = 1; i <= 8; i++) {
      r.async.elapse(const Duration(milliseconds: 500));
      r.backend.setPosition(Duration(milliseconds: 200 + 500 * i));
      r.async.flushMicrotasks();
    }
    r.async.elapse(const Duration(milliseconds: 200));
    expect(r.link.sent, hasLength(sent));
    r.player.seek(const Duration(seconds: 90));
    r.async.elapse(const Duration(milliseconds: 200));
    expect(r.link.sent, hasLength(sent + 1));
    expect(r.link.of('state').last['pos'], 90000);
  });

  watchTest('nothing is sent after bye, or once the hellos stop', (r) {
    r.say({'op': 'hello'});
    r.say({'op': 'bye'});
    var sent = r.link.sent.length;
    r.player.playQueue(r.library.songs);
    r.async.elapse(const Duration(seconds: 1));
    expect(r.link.sent, hasLength(sent));

    r.say({'op': 'hello'});
    r.async.elapse(const Duration(seconds: 30));
    sent = r.link.sent.length;
    r.player.next();
    r.async.elapse(const Duration(seconds: 1));
    expect(r.link.sent, hasLength(sent));
  });

  watchTest('lists the playlists and a playlist', (r) {
    r.say({'op': 'list', 'id': 4, 'parent': MediaIds.playlists});
    final (node, lists) = r.link.sent.single;
    expect(node, 'w');
    expect(lists['re'], 4);
    expect(lists['items'], [
      {'id': 'playlist/p', 'title': 'Mix', 'detail': '3 songs', 'folder': true},
    ]);
    r.say({'op': 'list', 'id': 5, 'parent': 'playlist/p'});
    final songs = r.link.of('list').last;
    expect(songs['total'], 4);
    expect((songs['items']! as List).take(2), [
      {'id': 'shuffle/p', 'title': 'Shuffle'},
      {'id': 'entry/p/ea', 'title': 'Title a', 'detail': 'Artist a'},
    ]);
  });

  watchTest('a long list comes in pages far below a message\'s 100 kB', (r) {
    r.library.songs = [
      for (var i = 0; i < 120; i++) track('$i', title: '\u{1F3B5}' * 400),
    ];
    final ids = <Object?>[];
    for (var at = 0; at < 121; at += WatchHost.pageSize) {
      r.say({'op': 'list', 'id': at, 'parent': 'playlist/p', 'offset': at});
      final page = r.link.of('list').last;
      expect(page['total'], 121);
      expect(utf8.encode(jsonEncode(page)).length, lessThan(50000));
      ids.addAll([for (final i in page['items']! as List) (i as Map)['id']]);
    }
    expect(ids, hasLength(121));
    expect(ids.toSet(), hasLength(121));
  });

  watchTest('plays an item from its list, and says when it cannot', (r) {
    r.say({'op': 'play', 'id': 1, 'item': 'entry/p/eb'});
    expect(r.queue, ['a', 'b', 'c']);
    expect(r.player.state.current?.id, 'b');
    expect(r.player.state.playing, isTrue);
    expect(r.link.of('played').last, containsPair('ok', true));
    r.say({'op': 'play', 'id': 2, 'item': 'entry/p/gone'});
    expect(r.link.of('played').last, containsPair('ok', false));
  });

  watchTest('toggle pauses and plays; with nothing loaded it resumes', (r) {
    r.say({'op': 'toggle'});
    expect(r.queue, ['a', 'b', 'c']);
    expect(r.player.state.playing, isTrue);
    r.say({'op': 'toggle'});
    expect(r.player.state.playing, isFalse);
  });

  watchTest('a list that fails is answered with an error', (r) {
    r.library.fail = StateError('busy');
    r.say({'op': 'list', 'id': 9, 'parent': MediaIds.playlists});
    expect(r.link.sent.single.$2, containsPair('type', 'error'));
    expect(r.link.sent.single.$2, containsPair('re', 9));
  });

  watchTest('another version and nonsense are ignored', (r) {
    r.say({'op': 'hello'}, v: 2);
    r.say({'op': 'list', 'parent': 3});
    r.say({'op': 'what'});
    r.link.incoming.add((node: 'w', text: 'not json'));
    r.link.incoming.add((node: 'w', text: '[1]'));
    r.async.elapse(const Duration(seconds: 1));
    expect(r.link.sent, isEmpty);
  });
}
