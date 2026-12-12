import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:songies/core/result.dart';
import 'package:songies/data/database.dart';
import 'package:songies/player/audio_backend.dart';
import 'package:songies/player/player_service.dart';
import 'package:songies/player/track_resolver.dart';
import 'package:songies/recap/recap_music.dart';

import '../helpers/fake_audio_backend.dart';

Track _track(String id) => Track(
  id: id,
  clock: '0000000000001-00000-dev',
  originDevice: 'dev',
  deleted: false,
  localSeq: 1,
  source: 'yt',
  title: id,
  artist: 'A',
  durationMs: 180000,
  unavailable: false,
  searchText: id,
);

/// Streams for every song but [refused]; files for [local].
class _Resolver extends TrackResolver {
  final refused = <String>{};
  final local = <String>{};

  @override
  Future<Result<AudioSourceRef>> resolve(Track t) async =>
      refused.contains(t.id)
      ? const Err(Failure(FailureKind.notFound, 'refused'))
      : Ok(
          local.contains(t.id)
              ? FileSource('/music/${t.id}')
              : UrlSource(Uri.parse('https://x/${t.id}')),
        );
}

void main() {
  late Directory root;
  late Directory dir;
  late _Resolver resolver;
  late FakeAudioBackend mine;
  late PlayerService player;
  late List<FakeAudioBackend> engines;
  late Set<String> missing;

  /// Songs no engine can load.
  late Set<String> rejected;

  /// What each fetch does; by default it writes the file at once.
  late Future<bool> Function(String id, bool Function() cancelled) onFetch;
  late List<String> fetched;

  setUp(() {
    root = Directory.systemTemp.createTempSync('recap');
    dir = Directory(p.join(root.path, 'recap'));
    resolver = _Resolver();
    mine = FakeAudioBackend();
    player = PlayerService(mine, resolver);
    engines = [];
    missing = {};
    rejected = {};
    fetched = [];
    onFetch = (_, _) async => true;
  });
  tearDown(() async {
    await player.dispose();
    root.deleteSync(recursive: true);
  });

  RecapMusic make() => RecapMusic(
    player: player,
    resolver: resolver,
    trackById: (id) async => missing.contains(id) ? null : _track(id),
    fetch: (source, to, {cancelled}) async {
      final id = source.url.pathSegments.last;
      fetched.add(id);
      final ok = await onFetch(id, cancelled!);
      if (ok) to.writeAsStringSync(id);
      return ok;
    },
    dir: dir,
    engine: () {
      final e = FakeAudioBackend()
        ..onSetSource = (s) {
          final path = s is FileSource ? s.path : '';
          if (path.startsWith(dir.path) &&
              rejected.contains(File(path).readAsStringSync())) {
            throw StateError('rejected');
          }
        };
      engines.add(e);
      return e;
    },
    fade: const Duration(milliseconds: 100),
  );

  /// The songs started so far, in order, by id: a copy holds its own.
  List<String> played() {
    final all = <String>[];
    for (final e in engines) {
      all.addAll(e.sources);
    }
    return [
      for (final s in all)
        s.startsWith(dir.path) ? File(s).readAsStringSync() : s,
    ];
  }

  /// The song playing now.
  String? playing() {
    for (final e in engines) {
      if (!e.current.playing) continue;
      final s = e.sources.last;
      return s.startsWith(dir.path) ? File(s).readAsStringSync() : s;
    }
    return null;
  }

  Future<void> fadeOver() =>
      Future<void>.delayed(const Duration(milliseconds: 250));

  test('plays the copies, from a third in, fading between cards', () async {
    final music = make();
    await music.prepare(['a', 'b'], const []);
    await music.show(0);
    await fadeOver();
    expect(playing(), 'a');
    await music.show(1);
    await fadeOver();
    expect(playing(), 'b');
    expect(engines, hasLength(2));
    for (final e in engines) {
      final calls = e.calls;
      final at = calls.indexOf('seek:60000');
      expect(at, calls.indexWhere((c) => c.startsWith('setSource')) + 1);
      expect(calls.indexOf('play'), greaterThan(at));
    }
    await music.close();
  });

  test('files on the device are played as they are', () async {
    resolver.local.add('a');
    final music = make();
    await music.prepare(['a'], const []);
    expect(fetched, isEmpty);
    await music.show(0);
    expect(playing(), '/music/a');
    await music.close();
  });

  test('the same song on two cards just plays on', () async {
    final music = make();
    await music.prepare(['a', 'a', 'b'], const []);
    expect(fetched.where((f) => f == 'a'), hasLength(1));
    await music.show(0);
    await music.show(1);
    expect(played(), ['a']);
    await music.close();
  });

  test('a song that is not copied in time is streamed', () async {
    final gate = Completer<bool>();
    onFetch = (_, _) => gate.future;
    final music = make();
    await music.prepare(
      ['a'],
      const [],
      limit: const Duration(milliseconds: 20),
    );
    await music.show(0);
    expect(playing(), 'https://x/a');
    gate.complete(true);
    await music.close();
  });

  test('a deleted or refused song is replaced by a spare', () async {
    missing.add('a');
    resolver.refused.addAll(['b', 's1']);
    final music = make();
    await music.prepare(['a', 'b', 'c'], ['c', 's1', 's2', 's3']);
    await music.show(0);
    final first = playing();
    await fadeOver();
    await music.show(1);
    await fadeOver();
    final second = playing();
    // Not c, which has a card of its own.
    expect({first, second}, {'s2', 's3'});
    await music.close();
  });

  test('with no spare left the last song plays on', () async {
    resolver.refused.add('b');
    final music = make();
    await music.prepare(['a', 'b'], const []);
    await music.show(0);
    await music.show(1);
    await fadeOver();
    expect(playing(), 'a');
    await music.close();
  });

  test('a song the engine rejects is replaced', () async {
    final music = make();
    await music.prepare(['a', 'b'], ['s']);
    await music.show(0);
    await fadeOver();
    rejected.add('b');
    await music.show(1);
    await fadeOver();
    expect(playing(), 's');
    await music.close();
  });

  test('skipping fast ends on the last card asked for', () async {
    final gates = {
      for (final id in ['a', 'b', 'c']) id: Completer<bool>(),
    };
    onFetch = (id, _) => gates[id]!.future;
    final music = make();
    await music.prepare(
      ['a', 'b', 'c'],
      const [],
      limit: const Duration(milliseconds: 10),
    );
    unawaited(music.show(0));
    unawaited(music.show(1));
    unawaited(music.show(2));
    for (final g in gates.values) {
      g.complete(true);
    }
    await fadeOver();
    expect(playing(), anyOf('c', 'https://x/c'));
    expect(played(), hasLength(lessThanOrEqualTo(2)));
    await music.close();
  });

  test('forward and back while a song loads still plays it', () async {
    final slow = Completer<void>();
    final music = RecapMusic(
      player: player,
      resolver: resolver,
      trackById: (id) async {
        await slow.future;
        return _track(id);
      },
      fetch: (_, _, {cancelled}) async => false,
      dir: dir,
      engine: () {
        final e = FakeAudioBackend();
        engines.add(e);
        return e;
      },
      fade: const Duration(milliseconds: 50),
    );
    await music.prepare(
      ['a', 'b'],
      const [],
      limit: const Duration(milliseconds: 5),
    );
    unawaited(music.show(0));
    await pumpEventQueue();
    unawaited(music.show(1));
    unawaited(music.show(0));
    await pumpEventQueue();
    slow.complete();
    await fadeOver();
    expect(playing(), 'https://x/a');
    await music.close();
  });

  group('your music', () {
    Future<void> playMine() async {
      await player.playQueue([_track('mine')]);
      await pumpEventQueue();
      expect(player.state.playing, isTrue);
    }

    test('pauses for the first preview and carries on after', () async {
      await playMine();
      final music = make();
      await music.prepare(['a'], const []);
      // Still playing while the recap gets ready.
      expect(player.state.playing, isTrue);
      await music.show(0);
      expect(player.state.playing, isFalse);
      expect(player.state.queue.map((t) => t.id), ['mine']);
      await music.close();
      expect(player.state.playing, isTrue);
      expect(playing(), isNull);
    });

    test('stays paused when it was, and plays on without previews', () async {
      final music = make();
      await music.prepare(['a'], const []);
      await music.show(0);
      await music.close();
      expect(player.state.playing, isFalse);

      await playMine();
      resolver.refused.add('b');
      final silent = make();
      await silent.prepare(['b'], const []);
      await silent.show(0);
      expect(player.state.playing, isTrue);
      await silent.close();
      expect(player.state.playing, isTrue);
    });

    test('started again, it wins, and closing leaves it alone', () async {
      await playMine();
      final music = make();
      await music.prepare(['a', 'b'], const []);
      await music.show(0);
      await player.play();
      await fadeOver();
      expect(playing(), isNull);
      await music.show(1);
      await fadeOver();
      expect(playing(), isNull);
      await player.pause();
      await music.close();
      expect(player.state.playing, isFalse);
    });
  });

  test('mute, pause and resume', () async {
    final music = make();
    await music.prepare(['a'], const []);
    await music.show(0);
    await fadeOver();
    final e = engines.firstWhere((e) => e.current.playing);
    await music.setMuted(true);
    expect(e.calls.last, 'setVolume:0.0');
    await music.setMuted(false);
    expect(e.calls.last, 'setVolume:1.0');
    await music.pause();
    expect(playing(), isNull);
    await music.resume();
    expect(playing(), 'a');
    await music.close();
  });

  test('closing mid-fetch ends it and deletes the copies', () async {
    onFetch = (id, cancelled) async {
      while (id == 'b' && !cancelled()) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return id != 'b';
    };
    final music = make();
    await music.prepare(
      ['a', 'b'],
      const [],
      limit: const Duration(milliseconds: 50),
    );
    expect(dir.listSync(), isNotEmpty);
    await music.close();
    expect(dir.existsSync(), isFalse);
    expect(engines.every((e) => e.calls.last == 'dispose'), isTrue);
  });
}
