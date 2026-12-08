// SON-12: PlayerService fades into the next song when one plays to its end.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/core/result.dart';
import 'package:songies/player/audio_backend.dart';
import 'package:songies/player/player_service.dart';

import '../helpers/fake_audio_backend.dart';
import 'player_service_test.dart' show FakeResolver, track;

/// A [FakeAudioBackend] that can crossfade: records `<source>@<ms>`.
class FakeCrossfader extends FakeAudioBackend implements Crossfader {
  final fades = <String>[];

  @override
  bool fading = false;

  final tails = StreamController<Duration>.broadcast(sync: true);

  @override
  Stream<Duration> get fadeTails => tails.stream;

  @override
  Future<void> crossfadeTo(AudioSourceRef next, Duration fade) async {
    final label = switch (next) {
      FileSource(:final path) => path,
      UrlSource(:final url) => url.toString(),
    };
    fades.add('$label@${fade.inMilliseconds}');
    emit(const BackendState(playing: true));
  }
}

void main() {
  late FakeCrossfader backend;
  late FakeResolver resolver;
  late PlayerService player;
  late List<String> started;
  var seconds = 5;
  const s = Duration(seconds: 1);
  final a = track('a', durationMs: 200000);
  final b = track('b', durationMs: 200000);
  final c = track('c', durationMs: 200000);

  setUp(() {
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = original);
    backend = FakeCrossfader();
    resolver = FakeResolver();
    started = [];
    seconds = 5;
    player = PlayerService(
      backend,
      resolver,
      onTrackStarted: (t, _) async => started.add(t.id),
      crossfadeSeconds: () => seconds,
    );
  });

  tearDown(() => player.dispose());

  /// Plays [tracks] from the first, 200 s long, then runs its clock to [at].
  Future<void> playTo(
    List<dynamic> tracks,
    Duration at, {
    int index = 0,
  }) async {
    await player.playQueue([...tracks.cast()], startIndex: index);
    backend.setDuration(s * 200);
    for (final t in [at - s * 3, at - s * 2, at - s, at]) {
      backend.setPosition(t);
      await pumpEventQueue();
    }
  }

  test(
    'fades into the next song at the fade point; it is current at once',
    () async {
      await playTo([a, b, c], s * 195);
      expect(backend.fades, ['/music/b.mp3@5000']);
      expect(player.state.current?.id, 'b');
      expect(player.state.position, Duration.zero);
      expect(started, ['a', 'b']);
    },
  );

  test('the outgoing song\'s fade time is reported as its tail', () async {
    final tails = <String>[];
    player.fadeTails.listen(
      (t) => tails.add('${t.track.id}:${t.heard.inSeconds}'),
    );
    await playTo([a, b, c], s * 195);
    backend.tails.add(s * 5);
    await pumpEventQueue();
    expect(tails, ['a:5']);
  });

  test('a song played again fades into the same next song again', () async {
    await playTo([a, b, c], s * 195);
    expect(backend.fades, hasLength(1));
    await player.playAt(0);
    backend.setDuration(s * 200);
    for (final t in [192, 193, 194, 195]) {
      backend.setPosition(s * t);
      await pumpEventQueue();
    }
    expect(backend.fades, ['/music/b.mp3@5000', '/music/b.mp3@5000']);
  });

  test('not before the fade point', () async {
    await playTo([a, b], s * 193);
    expect(backend.fades, isEmpty);
    expect(player.state.current?.id, 'a');
  });

  test('never with repeat-one', () async {
    await player.playQueue([a, b]);
    player.cycleRepeat(); // all
    player.cycleRepeat(); // one
    expect(player.state.repeat, RepeatMode.one);
    backend.setDuration(s * 200);
    for (final t in [192, 194, 196, 198]) {
      backend.setPosition(s * t);
      await pumpEventQueue();
    }
    expect(backend.fades, isEmpty);
  });

  test('never on the last song with repeat off', () async {
    await playTo([a, b], s * 196, index: 1);
    expect(backend.fades, isEmpty);
  });

  test('repeat-all fades from the last song into the first', () async {
    await player.playQueue([a, b], startIndex: 1);
    player.cycleRepeat();
    expect(player.state.repeat, RepeatMode.all);
    backend.setDuration(s * 200);
    for (final t in [192, 194, 195]) {
      backend.setPosition(s * t);
      await pumpEventQueue();
    }
    expect(backend.fades, ['/music/a.mp3@5000']);
    expect(player.state.current?.id, 'a');
  });

  test('Next before the fade is a plain skip', () async {
    await playTo([a, b, c], s * 190);
    await player.next();
    expect(backend.fades, isEmpty);
    expect(backend.sources.last, '/music/b.mp3');
  });

  test('off: never fades, the song plays to its end', () async {
    seconds = 0;
    await playTo([a, b], s * 199);
    expect(backend.fades, isEmpty);
    backend.complete();
    await pumpEventQueue();
    expect(backend.sources.last, '/music/b.mp3');
  });

  test('a next song that does not resolve: no fade, the normal end', () async {
    resolver.failures['b'] = const Failure(FailureKind.network, 'offline');
    await playTo([a, b, c], s * 196);
    expect(backend.fades, isEmpty);
    expect(player.state.current?.id, 'a');
  });

  test('a short song gets a shorter fade', () async {
    final short = track('s', durationMs: 9000);
    await player.playQueue([short, b]);
    backend.setDuration(s * 9);
    for (final ms in [3000, 4500, 6000]) {
      backend.setPosition(Duration(milliseconds: ms));
      await pumpEventQueue();
    }
    expect(backend.fades, ['/music/b.mp3@3000']);
  });
}
