import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/core/result.dart';
import 'package:songies/data/database.dart';
import 'package:songies/player/audio_backend.dart';
import 'package:songies/player/player_service.dart';
import 'package:songies/player/session_memory.dart';
import 'package:songies/player/track_resolver.dart';

import '../helpers/fake_audio_backend.dart';

Track track(String id) => Track(
  id: id,
  clock: '0000000000001-00000-dev',
  originDevice: 'dev',
  deleted: false,
  localSeq: 1,
  source: 'local',
  title: 'Title $id',
  artist: 'Artist',
  durationMs: 180000,
  unavailable: false,
  searchText: '',
);

class _Resolver extends TrackResolver {
  bool offline = false;

  @override
  Future<Result<AudioSourceRef>> resolve(Track t) async => offline
      ? const Err(Failure(FailureKind.network, 'offline'))
      : Ok(FileSource(t.id));
}

/// What survives a restart: the settings and the library.
class Disk {
  final settings = <String, String?>{};
  final writes = <String>[];
  final library = {for (final id in 'abcdef'.split('')) id: track(id)};
}

/// One run of the app.
class Run {
  Run(this.async, this.disk) {
    player = PlayerService(backend, resolver);
    memory = SessionMemory(
      player,
      read: (k) async => disk.settings[k],
      write: (k, v) async {
        disk.writes.add(k);
        disk.settings[k] = v;
      },
      tracksByIds: (ids) async => {for (final id in ids) id: ?disk.library[id]},
      isGuest: () => guest,
    );
    memory.restore().then((_) => memory.follow());
    async.flushMicrotasks();
  }

  final FakeAsync async;
  final Disk disk;
  final backend = FakeAudioBackend();
  final resolver = _Resolver();
  late final PlayerService player;
  late final SessionMemory memory;
  bool guest = false;

  PlayerState get state => player.state;
  List<String> get queue => [for (final t in state.queue) t.id];

  void play(String ids, {int at = 0}) {
    player.playQueue(
      [for (final id in ids.split('')) disk.library[id]!],
      startIndex: at,
      sourcePlaylistId: 'pl',
    );
    wait();
  }

  void wait([Duration d = const Duration(seconds: 1)]) => async.elapse(d);
}

void runs(String name, void Function(Run Function() start, Disk disk) body) =>
    test(name, () {
      fakeAsync((async) {
        final disk = Disk();
        body(() => Run(async, disk), disk);
      });
    });

void main() {
  runs('the next start shows the last song where it was, not playing', (
    start,
    disk,
  ) {
    final before = start()..play('abc', at: 1);
    before.backend.setPosition(const Duration(seconds: 42));
    before.wait();

    final after = start();
    expect(after.queue, ['a', 'b', 'c']);
    expect(after.state.current?.id, 'b');
    expect(after.state.position, const Duration(seconds: 42));
    expect(after.state.duration, const Duration(minutes: 3));
    expect(after.state.sourcePlaylistId, 'pl');
    expect(after.state.playing, isFalse);
    // Nothing is loaded (or fetched) until play.
    expect(after.backend.calls, isEmpty);
  });

  runs('play goes on from that position', (start, disk) {
    final before = start()..play('abc', at: 1);
    before.backend.setPosition(const Duration(seconds: 42));
    before.wait();

    final after = start();
    // The idle engine reports its own zero position.
    after.backend.setPosition(Duration.zero);
    expect(after.state.position, const Duration(seconds: 42));
    after.player.play();
    after.wait();
    expect(after.backend.calls, ['setSource:b', 'seek:42000', 'play']);
    expect(after.state.position, const Duration(seconds: 42));
    expect(after.state.playing, isTrue);
    // Only once: the next song starts at its beginning.
    after.backend.clearCalls();
    after.player.next();
    after.wait();
    expect(after.backend.calls, ['setSource:c', 'play']);
  });

  runs('seeking before play moves where it goes on', (start, disk) {
    start().play('a');
    final after = start();
    after.player.seek(const Duration(seconds: 90));
    after.wait();
    expect(after.state.position, const Duration(seconds: 90));
    after.player.play();
    after.wait();
    expect(after.backend.calls, ['setSource:a', 'seek:90000', 'play']);
  });

  runs('previous before play starts the song over', (start, disk) {
    final before = start()..play('ab', at: 1);
    before.backend.setPosition(const Duration(seconds: 42));
    before.wait();
    final after = start();
    after.player.previous();
    after.wait();
    expect(after.backend.calls, ['setSource:b', 'play']);
  });

  runs('a play that fails offline keeps the position for the next try', (
    start,
    disk,
  ) {
    final before = start()..play('a');
    before.backend.setPosition(const Duration(seconds: 42));
    before.wait();
    final after = start();
    after.resolver.offline = true;
    after.player.play();
    after.wait();
    expect(after.state.playing, isFalse);
    expect(after.state.position, const Duration(seconds: 42));
    after.resolver.offline = false;
    after.player.play();
    after.wait();
    expect(after.backend.calls, contains('seek:42000'));
  });

  runs('a shuffled queue keeps its order, and can be unshuffled', (
    start,
    disk,
  ) {
    final before = start();
    before.player.setShuffle(true);
    before.play('abcdef', at: 2);
    final after = start();
    expect(after.state.shuffle, isTrue);
    expect(after.queue, before.queue);
    after.player.setShuffle(false);
    expect(after.queue, ['a', 'b', 'c', 'd', 'e', 'f']);
    expect(after.state.current?.id, 'c');
  });

  runs('songs the user queued still come next', (start, disk) {
    final before = start()..play('abc');
    before.player.addToQueue([disk.library['e']!]);
    before.wait();
    final after = start();
    expect(after.queue, ['a', 'e', 'b', 'c']);
    expect(after.state.queuedAhead, 1);
  });

  runs('songs gone from the library are left out', (start, disk) {
    final before = start()..play('abcd', at: 2);
    before.backend.setPosition(const Duration(seconds: 42));
    before.wait();
    disk.library.remove('a');
    final after = start();
    expect(after.queue, ['b', 'c', 'd']);
    expect(after.state.current?.id, 'c');
    expect(after.state.position, const Duration(seconds: 42));

    disk.library.remove('c');
    final later = start();
    expect(later.queue, ['b', 'd']);
    expect(later.state.current?.id, 'd');
    expect(later.state.position, Duration.zero);
  });

  runs('nothing saved, nothing left or junk: an empty player', (start, disk) {
    expect(start().queue, isEmpty);
    start().play('a');
    disk.library.remove('a');
    expect(start().queue, isEmpty);
    for (final junk in ['', '[]', '{"ids":3}', '{"ids":[1]}', 'null']) {
      disk.settings[kLastQueue] = junk;
      disk.settings[kLastPlace] = junk;
      expect(start().queue, isEmpty, reason: junk);
    }
  });

  runs('an emptied queue stays empty', (start, disk) {
    final run = start()..play('a');
    run.player.removeAt(0);
    run.wait();
    expect(start().queue, isEmpty);
  });

  runs('playing on writes only the place, every few seconds', (start, disk) {
    final run = start()..play('abc');
    disk.writes.clear();
    for (var i = 1; i <= 100; i++) {
      run.backend.setPosition(Duration(milliseconds: 200 * i));
      run.wait(const Duration(milliseconds: 200));
    }
    expect(disk.writes.toSet(), {kLastPlace});
    expect(disk.writes.length, inInclusiveRange(3, 5));
  });

  runs("a room host's queue is not saved", (start, disk) {
    final run = start()..play('abc');
    run.guest = true;
    run.play('def');
    expect(start().queue, ['a', 'b', 'c']);
  });
}
