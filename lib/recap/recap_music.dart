import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/log.dart';
import '../core/result.dart';
import '../data/database.dart' show Track;
import '../player/audio_backend.dart';
import '../player/crossfade_backend.dart';
import '../player/player_service.dart';
import '../player/track_resolver.dart';

/// Copies a stream to a file (see `fetchPreview`).
typedef PreviewFetch = Future<bool> Function(
  UrlSource source,
  File to, {
  bool Function()? cancelled,
});

/// The songs under the recap's cards, on a player of their own: they never
/// reach [player]'s queue, and so are never counted, reported or shown as
/// what you listen to. [player]'s own music is paused once the first one
/// plays, and carries on at [close].
class RecapMusic {
  RecapMusic({
    required this.player,
    required this.resolver,
    required this.trackById,
    required this.fetch,
    required this.dir,
    required AudioBackend Function() engine,
    this.fade = const Duration(milliseconds: 1200),
  }) {
    _engine = CrossfadeBackend(() => _FromTheMiddle(engine(), _startOf));
  }

  final PlayerService player;
  final TrackResolver resolver;
  final Future<Track?> Function(String id) trackById;
  final PreviewFetch fetch;

  /// Where the copies go; deleted at [close].
  final Directory dir;
  final Duration fade;

  late final CrossfadeBackend _engine;

  /// The songs by the card's track id.
  final Map<String, _Slot> _slots = {};
  final Queue<String> _spares = Queue();
  final Map<AudioSourceRef, Duration> _starts = {};
  List<String?> _cards = const [];
  final List<Future<void>> _fetching = [];
  int _files = 0;

  int? _wanted;

  /// A card was asked for since [_run] last looked.
  bool _asked = false;
  Completer<void> _changed = Completer();
  Future<void>? _running;
  String? _playing;

  bool _muted = false;
  bool _silenced = false;
  bool _closed = false;

  /// [player] was playing when the first preview started.
  bool _resumeMine = false;
  StreamSubscription<PlayerState>? _mine;

  Duration _startOf(AudioSourceRef s) => _starts[s] ?? Duration.zero;

  /// Fetches the songs of [cards] (one per card, in order; null for none),
  /// with [spares] for those that can't play. Done when the first two cards'
  /// songs are there, or after [limit].
  Future<void> prepare(
    List<String?> cards,
    List<String> spares, {
    Duration limit = const Duration(seconds: 10),
  }) async {
    _cards = cards;
    _spares.addAll(spares.where((s) => !cards.contains(s)));
    for (final id in cards.nonNulls) {
      _slots.putIfAbsent(id, () => _Slot(id));
    }
    final waiting = Queue.of(_slots.values);
    Future<void> worker() async {
      while (waiting.isNotEmpty && !_closed) {
        await _fill(waiting.removeFirst());
      }
    }

    for (var i = 0; i < 3; i++) {
      _fetching.add(worker());
    }
    final first = [
      for (final id in cards.take(2).nonNulls) _slots[id]!.done.future,
    ];
    await Future.wait(first).timeout(limit, onTimeout: () => const []);
  }

  /// Finds something to play for [slot]: its song, else the next spare.
  Future<void> _fill(_Slot slot) async {
    String? id = slot.trackId;
    while (id != null && !_closed) {
      slot.trackId = id;
      final source = await _resolve(id);
      if (source != null) {
        slot.source = source;
        if (!slot.playable.isCompleted) slot.playable.complete();
        if (source is UrlSource) await _copy(slot, source);
        break;
      }
      id = _spares.isEmpty ? null : _spares.removeFirst();
    }
    if (!slot.playable.isCompleted) slot.playable.complete();
    if (!slot.done.isCompleted) slot.done.complete();
  }

  Future<AudioSourceRef?> _resolve(String id) async {
    try {
      final track = await trackById(id);
      if (track == null) return null;
      switch (await resolver.resolve(track)) {
        case Ok(:final value):
          _starts[value] = _middle(track);
          return value;
        case Err(:final failure):
          AppLog.i('recap: no preview of $id: ${failure.message}');
      }
    } catch (e) {
      AppLog.w('recap: no preview of $id: $e');
    }
    return null;
  }

  /// A third of the way in, where a chorus tends to be.
  static Duration _middle(Track t) => t.durationMs > 0
      ? Duration(milliseconds: t.durationMs ~/ 3)
      : const Duration(seconds: 30);

  Future<void> _copy(_Slot slot, UrlSource source) async {
    try {
      await dir.create(recursive: true);
      final to = File(p.join(dir.path, 'preview-${_files++}'));
      if (!await fetch(source, to, cancelled: () => _closed)) return;
      final file = FileSource(to.path);
      _starts[file] = _startOf(source);
      slot.source = file;
    } catch (e) {
      // It is streamed instead.
      AppLog.w('recap: fetching a preview failed: $e');
    }
  }

  /// Fades to the song of card [index]. Only the last card asked for counts.
  Future<void> show(int index) {
    _wanted = index;
    _asked = true;
    _changed.complete();
    _changed = Completer();
    return _running ??= _run().whenComplete(() => _running = null);
  }

  Future<void> _run() async {
    while (_asked && !_closed && !_silenced) {
      _asked = false;
      final index = _wanted!;
      final slot = _slots[_cards.elementAtOrNull(index)];
      if (slot == null) continue;
      // Waits for the song, unless another card comes meanwhile.
      await Future.any([slot.playable.future, _changed.future]);
      while (index == _wanted && !_closed && !_silenced) {
        final source = slot.source;
        if (source == null || slot.trackId == _playing) break;
        try {
          await _engine.setVolume(_muted ? 0 : player.state.volume);
          await _engine.crossfadeTo(source, fade);
          _playing = slot.trackId;
          if (!_closed && !_silenced) await _takeOver();
        } catch (e) {
          AppLog.w('recap: a preview failed to play: $e');
          if (_spares.isEmpty) {
            slot.source = null;
          } else {
            slot
              ..source = null
              ..trackId = _spares.removeFirst();
            await _fill(slot);
          }
        }
      }
    }
  }

  /// Pauses your music, and gives way if it is started again.
  Future<void> _takeOver() async {
    if (_mine != null) return;
    _resumeMine = player.state.playing;
    var paused = !_resumeMine;
    _mine = player.states.listen((s) {
      if (!s.playing) {
        paused = true;
      } else if (paused) {
        _giveWay();
      }
    });
    if (_resumeMine) await player.pause();
  }

  void _giveWay() {
    _silenced = true;
    _resumeMine = false;
    unawaited(_quietly(_engine.stop));
  }

  Future<void> pause() => _quietly(_engine.pause);

  Future<void> resume() async {
    if (_playing != null && !_silenced) await _quietly(_engine.play);
  }

  Future<void> setMuted(bool muted) {
    _muted = muted;
    return _quietly(() => _engine.setVolume(muted ? 0 : player.state.volume));
  }

  /// Ends the previews, gives your music back and deletes the copies.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_changed.isCompleted) _changed.complete();
    await _mine?.cancel();
    await _quietly(_engine.stop);
    if (_resumeMine) await _quietly(player.play);
    await _running;
    await _quietly(_engine.dispose);
    // Windows can't delete a file that is still being written.
    await Future.wait(_fetching);
    deleteRecapCopies(dir);
  }

  Future<void> _quietly(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      AppLog.w('recap: $e');
    }
  }
}

/// Deletes the fetched songs; also run at start, for an app killed mid-recap.
void deleteRecapCopies(Directory dir) {
  try {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  } on FileSystemException catch (e) {
    AppLog.w('recap: could not delete the previews: $e');
  }
}

/// What one song's cards play: the song, or the spare that stands in for it.
class _Slot {
  _Slot(this.trackId);

  String trackId;

  /// The stream, then its copy; null while unknown or when nothing plays.
  AudioSourceRef? source;

  /// [source] is known (or there is none).
  final playable = Completer<void>();

  /// Copied too, or not going to be.
  final done = Completer<void>();
}

/// An engine that starts each source at [startOf] it.
class _FromTheMiddle implements AudioBackend {
  _FromTheMiddle(this._inner, this._startOf);

  final AudioBackend _inner;
  final Duration Function(AudioSourceRef) _startOf;

  @override
  Future<void> setSource(AudioSourceRef s) async {
    await _inner.setSource(s);
    await _inner.seek(_startOf(s));
  }

  @override
  Future<void> play() => _inner.play();
  @override
  Future<void> pause() => _inner.pause();
  @override
  Future<void> seek(Duration d) => _inner.seek(d);
  @override
  Future<void> stop() => _inner.stop();
  @override
  Future<void> setVolume(double volume) => _inner.setVolume(volume);
  @override
  Future<void> setSpeed(double speed) => _inner.setSpeed(speed);
  @override
  Stream<BackendState> get states => _inner.states;
  @override
  Stream<Object> get errors => _inner.errors;
  @override
  Future<void> dispose() => _inner.dispose();
}
