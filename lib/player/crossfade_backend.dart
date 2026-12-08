import 'dart:async';

import '../core/log.dart';
import 'audio_backend.dart';
import 'crossfade.dart';

/// An [AudioBackend] over up to two engines that take turns, so one song can
/// fade into the next (SON-12). Until the first fade there is one engine and
/// every call goes to it, as with a plain backend.
///
/// During a fade the incoming engine is the current one: [states] and
/// [errors] are its, and the outgoing engine only fades out. Any command
/// other than pause, play, volume and speed first silences the outgoing
/// song over [kCutRamp], then applies to the incoming one.
class CrossfadeBackend implements AudioBackend, Crossfader {
  CrossfadeBackend(this._create, {this.onReleased}) {
    _follow(_current = _create());
  }

  final AudioBackend Function() _create;

  /// Told about each engine this disposes (the Android equalizer lets go of
  /// its effect).
  final void Function(AudioBackend engine)? onReleased;

  late AudioBackend _current;
  AudioBackend? _idle;
  AudioBackend? _outgoing;

  /// The old engine while it is being silenced and stopped, and when that
  /// is done: a new fade waits for it, so it is reused and never doubled.
  AudioBackend? _stopping;
  Future<void>? _stopped;

  /// releaseIdle came while no engine was idle yet.
  bool _releaseWhenIdle = false;
  bool _disposed = false;

  final _states = StreamController<BackendState>.broadcast(sync: true);
  final _errors = StreamController<Object>.broadcast(sync: true);
  final _tails = StreamController<Duration>.broadcast(sync: true);
  StreamSubscription<BackendState>? _stateSub;
  StreamSubscription<Object>? _errorSub;
  StreamSubscription<Object>? _outgoingErrorSub;

  double _volume = 1;
  double _speed = 1;

  Timer? _timer;
  Duration _fade = Duration.zero;
  Duration _elapsed = Duration.zero;
  bool _paused = false;

  @override
  bool get fading => _outgoing != null;

  void _follow(AudioBackend engine) {
    _stateSub?.cancel();
    _errorSub?.cancel();
    _stateSub = engine.states.listen(_states.add);
    _errorSub = engine.errors.listen(_errors.add);
  }

  @override
  Future<void> crossfadeTo(AudioSourceRef next, Duration fade) async {
    if (fading) await _cut();
    final stopping = _stopped;
    if (stopping != null) await stopping;
    final incoming = _idle ??= _create();
    try {
      await incoming.setVolume(0);
      await incoming.setSpeed(_speed);
      await incoming.setSource(next);
      await incoming.play();
    } catch (_) {
      await _quietly(incoming.stop);
      rethrow;
    }
    _idle = null;
    final outgoing = _outgoing = _current;
    _current = incoming;
    _follow(incoming);
    // A failing outgoing song only ends the fade early.
    _outgoingErrorSub = outgoing.errors.listen((_) => unawaited(_finish()));
    _fade = fade;
    _elapsed = Duration.zero;
    _paused = false;
    _applyGains();
    _timer = Timer.periodic(kFadeTick, (_) {
      if (_paused) return;
      _elapsed += kFadeTick;
      if (_elapsed >= _fade) {
        unawaited(_finish());
      } else {
        _applyGains();
      }
    });
  }

  double get _progress => _fade == Duration.zero
      ? 1
      : _elapsed.inMicroseconds / _fade.inMicroseconds;

  void _applyGains() {
    final g = fadeGains(_progress);
    final outgoing = _outgoing;
    if (outgoing != null) _setVolume(outgoing, _volume * g.outgoing);
    _setVolume(_current, _volume * g.incoming);
  }

  /// The fade is over: the outgoing engine stops and waits for the next one.
  Future<void> _finish() async {
    final outgoing = _outgoing;
    if (outgoing == null) return;
    _tails.add(_elapsed < _fade ? _elapsed : _fade);
    _endFade();
    _setVolume(_current, _volume);
    await _park(outgoing, () => _quietly(outgoing.stop));
  }

  /// Silences the outgoing song quickly (the user acted mid-fade).
  Future<void> _cut() async {
    final outgoing = _outgoing;
    if (outgoing == null) return;
    final from = fadeGains(_progress).outgoing * _volume;
    _tails.add(_elapsed);
    _endFade();
    _setVolume(_current, _volume);
    await _park(outgoing, () async {
      const steps = 4;
      for (var i = 1; i <= steps; i++) {
        await Future<void>.delayed(kCutRamp ~/ steps);
        if (_disposed) return;
        _setVolume(outgoing, from * (1 - i / steps));
      }
      await _quietly(outgoing.stop);
    });
  }

  /// Winds [engine] down with [windDown], then keeps it as the idle engine.
  Future<void> _park(AudioBackend engine, Future<void> Function() windDown) {
    _stopping = engine;
    return _stopped = () async {
      await windDown();
      if (_disposed) return;
      _stopping = null;
      _stopped = null;
      _idle = engine;
      if (_releaseWhenIdle) {
        _releaseWhenIdle = false;
        await releaseIdle();
      }
    }();
  }

  void _endFade() {
    _timer?.cancel();
    _timer = null;
    _outgoingErrorSub?.cancel();
    _outgoingErrorSub = null;
    _outgoing = null;
    _paused = false;
  }

  void _setVolume(AudioBackend engine, double v) {
    engine.setVolume(v).catchError((Object e) {
      AppLog.w('Setting a crossfade volume failed: $e');
    });
  }

  Future<void> _quietly(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      AppLog.w('Crossfade: an engine call failed: $e');
    }
  }

  /// Disposes the waiting engine (crossfade was turned off).
  Future<void> releaseIdle() async {
    // Mid-fade: the old engine becomes idle when the fade ends.
    if (fading || _stopping != null) {
      _releaseWhenIdle = true;
      return;
    }
    final idle = _idle;
    if (idle == null) return;
    _idle = null;
    onReleased?.call(idle);
    await idle.dispose();
  }

  @override
  Future<void> setSource(AudioSourceRef s) async {
    // Not fading: no extra wait, so calls keep their order.
    if (fading) await _cut();
    if (_disposed) return;
    await _current.setSource(s);
  }

  @override
  Future<void> play() async {
    final outgoing = _outgoing;
    _paused = false;
    if (outgoing != null) await outgoing.play();
    await _current.play();
  }

  @override
  Future<void> pause() async {
    final outgoing = _outgoing;
    if (outgoing != null) {
      _paused = true;
      await outgoing.pause();
    }
    await _current.pause();
  }

  @override
  Future<void> seek(Duration d) async {
    // Not fading: no extra wait, so calls keep their order.
    if (fading) await _cut();
    if (_disposed) return;
    await _current.seek(d);
  }

  @override
  Future<void> stop() async {
    // Not fading: no extra wait, so calls keep their order.
    if (fading) await _cut();
    if (_disposed) return;
    await _current.stop();
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    if (fading) {
      _applyGains();
    } else {
      await _current.setVolume(volume);
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed;
    await _outgoing?.setSpeed(speed);
    await _current.setSpeed(speed);
  }

  @override
  Stream<BackendState> get states => _states.stream;

  @override
  Stream<Object> get errors => _errors.stream;

  @override
  Stream<Duration> get fadeTails => _tails.stream;

  @override
  Future<void> dispose() async {
    _disposed = true;
    final engines = {_current, ?_idle, ?_outgoing, ?_stopping};
    _endFade();
    // Not awaited: a cancel's future can belong to another zone (tests).
    unawaited(_stateSub?.cancel());
    unawaited(_errorSub?.cancel());
    for (final e in engines) {
      await e.dispose();
    }
    await _states.close();
    await _errors.close();
    await _tails.close();
  }
}
