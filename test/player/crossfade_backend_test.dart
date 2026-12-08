import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/player/audio_backend.dart';
import 'package:songies/player/crossfade_backend.dart';

import '../helpers/fake_audio_backend.dart';

/// The last volume [f] was set to (1 when never set).
double vol(FakeAudioBackend f) {
  final v = f.calls.lastWhere(
    (c) => c.startsWith('setVolume:'),
    orElse: () => 'setVolume:1',
  );
  return double.parse(v.substring('setVolume:'.length));
}

void main() {
  late List<FakeAudioBackend> made;
  late List<AudioBackend> released;
  late CrossfadeBackend b;
  const next = FileSource('/next.mp3');

  setUp(() {
    made = [];
    released = [];
    b = CrossfadeBackend(
      () => FakeAudioBackend()..also(made.add),
      onReleased: released.add,
    );
  });

  /// Loads and plays a first song on [b], at full volume.
  void start(FakeAsync async) {
    b.setSource(const FileSource('/a.mp3'));
    b.play();
    async.flushMicrotasks();
  }

  test('one engine until the first fade', () {
    fakeAsync((async) {
      start(async);
      expect(made, hasLength(1));
      expect(made[0].sources, ['/a.mp3']);
      expect(b.fading, isFalse);
    });
  });

  test('fades equal-power over the time given, then stops the old song', () {
    fakeAsync((async) {
      start(async);
      b.crossfadeTo(next, const Duration(seconds: 5));
      async.flushMicrotasks();
      final (a, n) = (made[0], made[1]);
      expect(n.sources, ['/next.mp3']);
      expect(b.fading, isTrue);
      expect(vol(a), closeTo(1, 1e-6));
      expect(vol(n), closeTo(0, 1e-6));
      async.elapse(const Duration(milliseconds: 2500));
      expect(vol(a), closeTo(0.7071, 1e-3));
      expect(vol(n), closeTo(0.7071, 1e-3));
      async.elapse(const Duration(milliseconds: 2600));
      expect(b.fading, isFalse);
      expect(a.stopCalls, 1);
      expect(vol(n), closeTo(1, 1e-6));
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('reports the incoming song from the fade\'s start', () {
    fakeAsync((async) {
      final seen = <BackendState>[];
      b.states.listen(seen.add);
      start(async);
      b.crossfadeTo(next, const Duration(seconds: 5));
      async.flushMicrotasks();
      seen.clear();
      made[0].setPosition(const Duration(seconds: 199));
      made[0].complete();
      made[1].setPosition(const Duration(seconds: 1));
      expect(seen, hasLength(1));
      expect(seen.single.position, const Duration(seconds: 1));
      async.elapse(const Duration(seconds: 6));
    });
  });

  test('a pause freezes the fade; play resumes both and finishes it', () {
    fakeAsync((async) {
      start(async);
      b.crossfadeTo(next, const Duration(seconds: 5));
      async.elapse(const Duration(seconds: 2));
      b.pause();
      async.flushMicrotasks();
      expect(made[0].current.playing, isFalse);
      expect(made[1].current.playing, isFalse);
      async.elapse(const Duration(seconds: 10));
      expect(b.fading, isTrue);
      b.play();
      async.flushMicrotasks();
      expect(made[0].current.playing, isTrue);
      async.elapse(const Duration(milliseconds: 2900));
      expect(b.fading, isTrue);
      async.elapse(const Duration(milliseconds: 200));
      expect(b.fading, isFalse);
    });
  });

  test('a seek mid-fade cuts the old song quickly, then seeks the new', () {
    fakeAsync((async) {
      start(async);
      b.crossfadeTo(next, const Duration(seconds: 5));
      async.elapse(const Duration(seconds: 2));
      b.seek(const Duration(seconds: 30));
      async.elapse(const Duration(milliseconds: 100));
      expect(vol(made[0]), closeTo(0, 1e-6));
      expect(made[0].stopCalls, 1);
      expect(made[1].calls, contains('seek:30000'));
      expect(vol(made[1]), closeTo(1, 1e-6));
      expect(b.fading, isFalse);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('the user volume scales the fade', () {
    fakeAsync((async) {
      start(async);
      b.setVolume(0.5);
      b.crossfadeTo(next, const Duration(seconds: 2));
      async.elapse(const Duration(seconds: 1));
      expect(vol(made[1]), closeTo(0.5 * 0.7071, 1e-3));
      async.elapse(const Duration(seconds: 2));
      expect(vol(made[1]), closeTo(0.5, 1e-6));
    });
  });

  test('a next song that fails to load leaves the current one playing', () {
    // The second engine (made inside crossfadeTo) fails its load.
    var n = 0;
    final engines = <FakeAudioBackend>[];
    final c = CrossfadeBackend(() {
      final f = FakeAudioBackend();
      if (n++ == 1) f.failNext.add('setSource');
      engines.add(f);
      return f;
    });
    fakeAsync((async) {
      c.setSource(const FileSource('/a.mp3'));
      c.play();
      async.flushMicrotasks();
      Object? error;
      c.crossfadeTo(next, const Duration(seconds: 5)).catchError((Object e) {
        error = e;
      });
      async.flushMicrotasks();
      expect(error, isNotNull);
      expect(c.fading, isFalse);
      expect(engines[0].current.playing, isTrue);
      c.seek(const Duration(seconds: 3));
      async.flushMicrotasks();
      expect(engines[0].calls, contains('seek:3000'));
    });
  });

  test('reports how long each outgoing song played in its fade', () {
    fakeAsync((async) {
      final tails = <Duration>[];
      b.fadeTails.listen(tails.add);
      start(async);
      b.crossfadeTo(next, const Duration(seconds: 5));
      async.elapse(const Duration(seconds: 6));
      expect(tails, [const Duration(seconds: 5)]);
      // Cut after 2 s, with a 10 s pause in between that doesn't count.
      b.crossfadeTo(const FileSource('/c.mp3'), const Duration(seconds: 5));
      async.elapse(const Duration(seconds: 1));
      b.pause();
      async.elapse(const Duration(seconds: 10));
      b.play();
      async.elapse(const Duration(seconds: 1));
      b.seek(Duration.zero);
      async.elapse(const Duration(milliseconds: 200));
      expect(tails, [const Duration(seconds: 5), const Duration(seconds: 2)]);
    });
  });

  test('speed reaches both songs during a fade', () {
    fakeAsync((async) {
      start(async);
      b.crossfadeTo(next, const Duration(seconds: 5));
      async.elapse(const Duration(seconds: 1));
      b.setSpeed(1.25);
      async.flushMicrotasks();
      expect(made[0].calls, contains('setSpeed:1.25'));
      expect(made[1].calls.last, 'setSpeed:1.25');
      async.elapse(const Duration(seconds: 5));
    });
  });

  group('engines are never lost', () {
    test('dispose mid-fade disposes both engines', () {
      fakeAsync((async) {
        // Made in the fake zone, so its cleanup can finish here.
        b = CrossfadeBackend(() => FakeAudioBackend()..also(made.add));
        made.removeRange(0, made.length - 1);
        start(async);
        b.crossfadeTo(next, const Duration(seconds: 5));
        async.elapse(const Duration(seconds: 1));
        b.dispose();
        async.flushMicrotasks();
        expect(made[0].calls, contains('dispose'));
        expect(made[1].calls, contains('dispose'));
      });
    });

    test('dispose while the old song is being cut disposes it', () {
      fakeAsync((async) {
        // Made in the fake zone, so its cleanup can finish here.
        b = CrossfadeBackend(() => FakeAudioBackend()..also(made.add));
        made.removeRange(0, made.length - 1);
        start(async);
        b.crossfadeTo(next, const Duration(seconds: 5));
        async.elapse(const Duration(seconds: 1));
        b.seek(Duration.zero);
        b.dispose();
        async.elapse(const Duration(milliseconds: 200));
        expect(made[0].calls, contains('dispose'));
      });
    });

    test('a fade right after a cut reuses the cut engine', () {
      fakeAsync((async) {
        start(async);
        b.crossfadeTo(next, const Duration(seconds: 5));
        async.elapse(const Duration(seconds: 1));
        b.seek(const Duration(seconds: 190));
        b.crossfadeTo(const FileSource('/c.mp3'), const Duration(seconds: 5));
        async.elapse(const Duration(seconds: 6));
        expect(made, hasLength(2));
        expect(made[0].sources.last, '/c.mp3');
      });
    });

    test('releaseIdle mid-fade releases the old engine once it is done', () {
      fakeAsync((async) {
        start(async);
        b.crossfadeTo(next, const Duration(seconds: 2));
        async.elapse(const Duration(seconds: 1));
        b.releaseIdle();
        async.elapse(const Duration(seconds: 2));
        expect(made[0].calls.last, 'dispose');
        expect(released, [made[0]]);
      });
    });
  });

  test('releaseIdle disposes the idle engine', () {
    fakeAsync((async) {
      start(async);
      b.crossfadeTo(next, const Duration(seconds: 1));
      async.elapse(const Duration(seconds: 2));
      b.releaseIdle();
      async.flushMicrotasks();
      expect(made[0].calls.last, 'dispose');
      expect(released, [made[0]]);
      // The next fade makes a fresh engine.
      b.crossfadeTo(const FileSource('/c.mp3'), const Duration(seconds: 1));
      async.elapse(const Duration(seconds: 2));
      expect(made, hasLength(3));
    });
  });
}

extension<T> on T {
  T also(void Function(T) f) {
    f(this);
    return this;
  }
}
