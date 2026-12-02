import 'dart:async';
import 'dart:convert';

import '../core/log.dart';
import '../data/database.dart';
import '../data/settings_repository.dart';
import 'player_service.dart';

export '../data/settings_repository.dart' show kLastPlace, kLastQueue;

/// Remembers the queue and the place in it across restarts (SON-56).
///
/// Two settings, so playing on rewrites only the small one:
/// - [kLastQueue]: `{ids, ahead, order?, playlist?}` (see [PlayerSession]);
/// - [kLastPlace]: `{id, index, pos}`, the current song and how far it was.
///
/// Reacts to player events only: nothing is written while nothing plays.
class SessionMemory {
  SessionMemory(
    this._player, {
    required this._read,
    required this._write,
    required this._tracksByIds,
    required this._isGuest,
  });

  /// Changes gather this long before a write.
  static const Duration quiet = Duration(milliseconds: 300);

  /// While a song plays, its position is written this often.
  static const Duration positionStep = Duration(seconds: 5);

  final PlayerService _player;
  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String? value) _write;
  final Future<Map<String, Track>> Function(List<String> ids) _tracksByIds;

  /// A Listen together guest's player holds the host's queue: not saved.
  final bool Function() _isGuest;

  StreamSubscription<PlayerState>? _sub;
  Timer? _timer;
  Future<void> _writing = Future<void>.value();

  /// The state last saved (or restored).
  late PlayerState _saved = _player.state;
  bool _queueChanged = false;

  /// Puts back what was saved. Songs no longer in the library are left out;
  /// if the current one is gone, the next one left takes its place.
  Future<void> restore() async {
    try {
      final session = await _load();
      if (session != null) await _player.restore(session);
    } catch (e, s) {
      AppLog.w('Restoring the last queue failed', e, s);
    }
  }

  Future<PlayerSession?> _load() async {
    final queueText = await _read(kLastQueue);
    final placeText = await _read(kLastPlace);
    if (queueText == null || placeText == null) return null;
    final q = jsonDecode(queueText) as Map<String, Object?>;
    final place = jsonDecode(placeText) as Map<String, Object?>;
    final ids = (q['ids']! as List<Object?>).cast<String>().toList();
    final index = place['index']! as int;
    final ahead = q['ahead'] as int? ?? 0;
    if (index < 0 || index >= ids.length) return null;

    final known = await _tracksByIds(ids);
    final queue = <Track>[];
    // Old index -> index among the songs left.
    final moved = <int, int>{};
    for (var i = 0; i < ids.length; i++) {
      final t = known[ids[i]];
      if (t == null) continue;
      moved[i] = queue.length;
      queue.add(t);
    }
    if (queue.isEmpty) return null;
    var at = index;
    while (at < ids.length && !moved.containsKey(at)) {
      at++;
    }
    final current = moved[at] ?? queue.length - 1;
    final order = (q['order'] as List<Object?>?)?.cast<int>();
    return PlayerSession(
      queue: queue,
      index: current,
      // Written apart from the queue: only trusted for the song it is of.
      position: queue[current].id == place['id']
          ? Duration(milliseconds: place['pos']! as int)
          : Duration.zero,
      queuedAhead: [
        for (var i = at + 1; i <= index + ahead; i++)
          if (moved.containsKey(i)) i,
      ].length,
      unshuffled: order == null ? null : [for (final i in order) ?moved[i]],
      sourcePlaylistId: q['playlist'] as String?,
    );
  }

  /// Saves the queue and the place from now on, as they change.
  void follow() {
    _saved = _player.state;
    _sub ??= _player.states.listen(_onState);
  }

  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
  }

  void _onState(PlayerState s) {
    if (_isGuest()) return;
    final last = _saved;
    if (!identical(s.queue, last.queue) ||
        s.shuffle != last.shuffle ||
        s.queuedAhead != last.queuedAhead ||
        s.sourcePlaylistId != last.sourcePlaylistId) {
      _queueChanged = true;
    } else if (s.index == last.index &&
        s.playing == last.playing &&
        (s.position - last.position).abs() < positionStep) {
      return;
    }
    _timer ??= Timer(quiet, _save);
  }

  void _save() {
    _timer = null;
    if (_isGuest()) return;
    final withQueue = _queueChanged;
    _queueChanged = false;
    _saved = _player.state;
    final s = _player.session;
    final queue = !withQueue || s == null
        ? null
        : jsonEncode({
            'ids': [for (final t in s.queue) t.id],
            'ahead': s.queuedAhead,
            'order': ?s.unshuffled,
            'playlist': ?s.sourcePlaylistId,
          });
    final place = s == null
        ? null
        : jsonEncode({
            'id': s.queue[s.index].id,
            'index': s.index,
            'pos': s.position.inMilliseconds,
          });
    _writing = _writing
        .then((_) async {
          if (withQueue) await _write(kLastQueue, queue);
          await _write(kLastPlace, place);
        })
        .catchError((Object e, StackTrace st) {
          AppLog.w('Saving the last queue failed', e, st);
        });
  }
}
