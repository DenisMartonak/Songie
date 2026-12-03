import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../core/log.dart';
import '../player/media_library.dart';
import '../player/player_inputs.dart';
import '../player/player_service.dart';
import 'device_volume.dart';
import 'watch_covers.dart';
import 'watch_link.dart';

/// The version of the messages below; both sides ignore any other. The watch
/// app's side is `Protocol.kt`.
const int kWatchProtocol = 1;

/// Answers the Songies watch app (SON-24): tells it what plays while it is
/// open, lists the library and takes its commands.
///
/// Every message is JSON with `v` ([kWatchProtocol]). From the watch:
///
/// - `{op: hello}` when it opens and every few seconds after: it wants the
///   state now and on every change, for [subscription];
/// - `{op: bye}`: not any more;
/// - `{op: list, id, parent, offset}`: one page of a folder ([MediaIds]);
/// - `{op: play, id, item}`: play an item;
/// - `{op: toggle | next | previous}`;
/// - `{op: volume, to}`: sets the phone's media volume;
/// - `{op: art, id, ref}`: the playing song's cover.
///
/// To the watch:
///
/// - `{type: state, loaded, title, artist, playing, buffering, pos, dur,
///   speed, art?, vol?, volMax?}` (`pos` and `dur` in ms; a `dur` of 0 is
///   unknown; `art` names the cover, when there is one; `vol` is the phone's
///   media volume, from 0 to `volMax`);
/// - `{type: art, re, data}`: the cover, a JPEG in base64;
/// - `{type: list, re, parent, offset, total, items: [{id, title, detail,
///   folder}]}`, or `{type: error, re}`: the answers, with the asking `id`;
/// - `{type: played, re, ok}`.
class WatchHost {
  WatchHost({
    required this._link,
    required this._player,
    required this._inputs,
    required this._browser,
    required this._volume,
    required this._covers,
    this.subscription = const Duration(seconds: 25),
    this.debounce = const Duration(milliseconds: 120),
    this._now = DateTime.now,
  });

  final WatchLink _link;
  final PlayerService _player;
  final PlayerInputs _inputs;
  final MediaBrowser _browser;
  final DeviceVolume _volume;
  final WatchCovers _covers;

  /// How long a hello keeps the state coming.
  final Duration subscription;
  final Duration debounce;
  final DateTime Function() _now;

  /// Items in one page of a list. A message holds 100 kB; with titles cut to
  /// [maxText] a page stays far below.
  static const int pageSize = 50;
  static const int maxText = 120;

  /// A jump further than this from where playback would be is told (a seek);
  /// the rest the watch works out itself.
  static const Duration seekTolerance = Duration(milliseconds: 800);

  /// The watches that are open, and until when.
  final Map<String, DateTime> _watching = {};

  StreamSubscription<WatchMessage>? _messages;
  StreamSubscription<PlayerState>? _states;
  Timer? _send;
  PlayerState? _told;
  DateTime? _toldAt;

  void start() {
    _messages ??= _link.messages.listen(
      (m) => unawaited(_onMessage(m)),
      onError: (Object e, StackTrace s) => AppLog.w('watch: link failed', e, s),
    );
  }

  void dispose() {
    _messages?.cancel();
    _messages = null;
    _stopStates();
  }

  // --- from the watch ------------------------------------------------------

  Future<void> _onMessage(WatchMessage m) async {
    final Object? j;
    try {
      j = jsonDecode(m.text);
    } on FormatException {
      return;
    }
    if (j is! Map || j['v'] != kWatchProtocol) return;
    try {
      switch (j['op']) {
        case 'hello':
          _watching[m.node] = _now().add(subscription);
          _states ??= _player.states.listen((_) => _changed());
          await _tell([m.node]);
        case 'bye':
          _watching.remove(m.node);
          if (_watching.isEmpty) _stopStates();
        case 'toggle':
          if (_player.state.current == null && _inputs.room == null) {
            await _browser.playOrResume();
          } else {
            await _inputs.togglePlay();
          }
        case 'next':
          await _inputs.next();
        case 'previous':
          await _inputs.previous();
        case 'volume':
          await _setVolume(j['to']);
        case 'art':
          await _art(m.node, j);
        case 'list':
          await _list(m.node, j);
        case 'play':
          await _play(m.node, j);
      }
    } catch (e, s) {
      AppLog.w('watch: ${j['op']} failed', e, s);
    }
  }

  Future<void> _setVolume(Object? to) async {
    final now = await _volume.read();
    if (to is! int || now == null) return;
    await _volume.set(to.clamp(0, now.max));
  }

  Future<void> _art(String node, Map<Object?, Object?> j) async {
    final re = j['id'];
    if (re is! int) return;
    final ref = _player.state.current?.artworkRef;
    final jpeg = ref != null && ref == j['ref']
        ? await _covers.jpeg(ref)
        : null;
    await _answer(
      node,
      jpeg == null
          ? {'type': 'error', 're': re}
          : {'type': 'art', 're': re, 'data': base64Encode(jpeg)},
    );
  }

  Future<void> _list(String node, Map<Object?, Object?> j) async {
    final re = j['id'];
    final parent = j['parent'];
    if (re is! int || parent is! String) return;
    final from = switch (j['offset']) {
      final int o when o > 0 => o,
      _ => 0,
    };
    final List<MediaNode> all;
    try {
      all = await _browser.children(parent);
    } catch (e, s) {
      AppLog.w('watch: listing $parent failed', e, s);
      return _answer(node, {'type': 'error', 're': re});
    }
    await _answer(node, {
      'type': 'list',
      're': re,
      'parent': parent,
      'offset': from,
      'total': all.length,
      'items': [
        for (final n in all.skip(from).take(pageSize))
          {
            'id': n.id,
            'title': _cut(n.title),
            if (n.detail case final d? when d.isNotEmpty) 'detail': _cut(d),
            if (n.folder) 'folder': true,
          },
      ],
    });
  }

  Future<void> _play(String node, Map<Object?, Object?> j) async {
    final re = j['id'];
    final item = j['item'];
    if (re is! int || item is! String) return;
    var ok = false;
    try {
      ok = await _browser.play(item);
    } catch (e, s) {
      AppLog.w('watch: playing $item failed', e, s);
    }
    await _answer(node, {'type': 'played', 're': re, 'ok': ok});
  }

  // --- to the watch --------------------------------------------------------

  Future<void> _answer(String node, Map<String, Object?> message) =>
      _link.send(node, jsonEncode({'v': kWatchProtocol, ...message}));

  static String _cut(String s) => s.length <= maxText
      ? s
      : '${String.fromCharCodes(s.runes.take(maxText - 1))}…';

  void _changed() {
    if (_send != null || !_news()) return;
    _send = Timer(debounce, () {
      _send = null;
      final now = _now();
      _watching.removeWhere((_, until) => until.isBefore(now));
      if (_watching.isEmpty) return _stopStates();
      unawaited(_tell(_watching.keys.toList()));
    });
  }

  /// Whether the player does something the watch can't work out from what it
  /// was told last.
  bool _news() {
    final a = _told;
    final at = _toldAt;
    if (a == null || at == null) return true;
    final b = _player.state;
    final advancing = a.playing && !a.buffering;
    final expected =
        a.position +
        (advancing ? _now().difference(at) * a.speed : Duration.zero);
    return a.current?.id != b.current?.id ||
        a.current?.title != b.current?.title ||
        a.current?.artist != b.current?.artist ||
        a.current?.artworkRef != b.current?.artworkRef ||
        a.playing != b.playing ||
        a.buffering != b.buffering ||
        a.duration != b.duration ||
        a.speed != b.speed ||
        (b.position - expected).abs() > seekTolerance;
  }

  Future<void> _tell(List<String> nodes) async {
    final volume = await _volume.read();
    final s = _player.state;
    _told = s;
    _toldAt = _now();
    final t = s.current;
    final art = t?.artworkRef;
    final hasArt = art != null && _covers.has(art);
    final duration = s.duration?.inMilliseconds ?? t?.durationMs ?? 0;
    for (final node in nodes) {
      await _answer(node, {
        'type': 'state',
        'loaded': t != null,
        'title': _cut(t?.title ?? ''),
        'artist': _cut(t?.artist ?? ''),
        'playing': s.playing,
        'buffering': s.buffering,
        'pos': max(0, s.position.inMilliseconds),
        'dur': max(0, duration),
        'speed': s.speed,
        if (hasArt) 'art': art,
        if (volume != null) ...{'vol': volume.level, 'volMax': volume.max},
      });
    }
  }

  void _stopStates() {
    _send?.cancel();
    _send = null;
    _states?.cancel();
    _states = null;
    _told = null;
    _toldAt = null;
  }
}
