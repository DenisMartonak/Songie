import 'dart:async';
import 'dart:math';

import 'package:songies/core/connectivity.dart';
import 'package:songies/core/log.dart';
import 'package:songies/core/result.dart';
import 'package:songies/data/database.dart';
import 'package:songies/player/audio_backend.dart';
import 'package:songies/player/crossfade.dart';
import 'package:songies/player/track_resolver.dart';
import 'package:songies/youtube/yt_models.dart';

enum RepeatMode { off, all, one }

/// Why a song was skipped without playing. [reason] is a raw failure text
/// (`ytdlp:<kind>:...` for YouTube, [PlayerService.fileMissingReason] for a
/// missing local file); the UI turns it into copy.
class PlayerNotice {
  const PlayerNotice({required this.trackTitle, required this.reason});

  final String trackTitle;
  final String reason;

  @override
  String toString() => 'PlayerNotice($trackTitle: $reason)';
}

/// Immutable snapshot of the player. [queue] is the *playing* order (already
/// shuffled when [shuffle] is on) and [index] is -1 when it is empty.
class PlayerState {
  const PlayerState({
    this.queue = const [],
    this.addedBy = const [],
    this.queuedAhead = 0,
    this.index = -1,
    this.playing = false,
    this.buffering = false,
    this.position = Duration.zero,
    this.buffered = Duration.zero,
    this.duration,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
    this.volume = 1.0,
    this.speed = 1.0,
    this.sourcePlaylistId,
    this.error,
    this.notice,
  });

  final List<Track> queue;

  /// Who put each [queue] entry there (a user id; null: not said), in step
  /// with [queue]. Empty when nothing tags the queue.
  final List<String?> addedBy;

  /// How many songs the user queued ([PlayerService.addToQueue]) wait right
  /// after the current one, ahead of the rest of what was played. Always 0
  /// for a room's guest, whose player only mirrors the host's order.
  final int queuedAhead;
  final int index;
  final bool playing;
  final bool buffering;
  final Duration position;

  /// How far the current source has been buffered (as the engine reports).
  final Duration buffered;
  final Duration? duration;
  final bool shuffle;
  final RepeatMode repeat;

  /// Output gain 0..1; not persisted.
  final double volume;

  /// How fast songs play (1.0: as recorded); not persisted.
  final double speed;
  final String? sourcePlaylistId;
  final String? error;

  /// The latest song skipped because it couldn't be played. Kept through the
  /// start that followed the skip; cleared by the next one.
  final PlayerNotice? notice;

  Track? get current =>
      index >= 0 && index < queue.length ? queue[index] : null;

  /// [addedBy] of the current entry.
  String? get currentAddedBy =>
      index >= 0 && index < addedBy.length ? addedBy[index] : null;

  /// The song the player will play after [current]: the next entry that is
  /// not unavailable, wrapping to the start only with [RepeatMode.all], never
  /// [current] itself. Null with [RepeatMode.one] (shuffle has already
  /// reordered [queue]).
  Track? get upNext {
    if (repeat == RepeatMode.one || current == null) return null;
    final n = queue.length;
    final last = repeat == RepeatMode.all ? index + n - 1 : n - 1;
    for (var i = index + 1; i <= last; i++) {
      final t = queue[i % n];
      if (!t.unavailable) return t;
    }
    return null;
  }

  static const Object _keep = Object();

  /// Nullable fields ([duration], [sourcePlaylistId], [error], [notice]) keep
  /// their value unless a new one (including an explicit null) is passed.
  PlayerState copyWith({
    List<Track>? queue,
    List<String?>? addedBy,
    int? queuedAhead,
    int? index,
    bool? playing,
    bool? buffering,
    Duration? position,
    Duration? buffered,
    Object? duration = _keep,
    bool? shuffle,
    RepeatMode? repeat,
    double? volume,
    double? speed,
    Object? sourcePlaylistId = _keep,
    Object? error = _keep,
    Object? notice = _keep,
  }) {
    return PlayerState(
      queue: queue ?? this.queue,
      addedBy: addedBy ?? this.addedBy,
      queuedAhead: queuedAhead ?? this.queuedAhead,
      index: index ?? this.index,
      playing: playing ?? this.playing,
      buffering: buffering ?? this.buffering,
      position: position ?? this.position,
      buffered: buffered ?? this.buffered,
      duration: identical(duration, _keep)
          ? this.duration
          : duration as Duration?,
      shuffle: shuffle ?? this.shuffle,
      repeat: repeat ?? this.repeat,
      volume: volume ?? this.volume,
      speed: speed ?? this.speed,
      sourcePlaylistId: identical(sourcePlaylistId, _keep)
          ? this.sourcePlaylistId
          : sourcePlaylistId as String?,
      error: identical(error, _keep) ? this.error : error as String?,
      notice: identical(notice, _keep) ? this.notice : notice as PlayerNotice?,
    );
  }
}

/// What was playing, to put back after a restart ([PlayerService.restore]).
class PlayerSession {
  const PlayerSession({
    required this.queue,
    required this.index,
    this.position = Duration.zero,
    this.queuedAhead = 0,
    this.unshuffled,
    this.sourcePlaylistId,
  });

  /// The playing order, with the current song at [index].
  final List<Track> queue;
  final int index;

  /// How far the current song was.
  final Duration position;

  /// See [PlayerState.queuedAhead].
  final int queuedAhead;

  /// While shuffle is on: the order without it, as indexes into [queue].
  final List<int>? unshuffled;
  final String? sourcePlaylistId;
}

/// A queue slot. Identity (not the track) distinguishes the same track queued
/// twice.
class _Entry {
  _Entry(this.track);

  /// Replaced by [PlayerService.updateTrack] when the row changes.
  Track track;

  /// Whether the engine-error retry (fresh stream URL) was already used.
  bool engineRetried = false;

  /// Added by [PlayerService.addToQueue] rather than being part of the queue
  /// that was played.
  bool queued = false;

  /// Who added it (a user id), as the command that made it said.
  String? addedBy;
}

/// [tracks] as entries, tagged from [addedBy] when it is in step with them.
List<_Entry> _entriesOf(List<Track> tracks, List<String?>? addedBy) {
  final tags = addedBy != null && addedBy.length == tracks.length
      ? addedBy
      : null;
  return [
    for (var i = 0; i < tracks.length; i++)
      _Entry(tracks[i])..addedBy = tags?[i],
  ];
}

/// The single source of truth for what is playing. Platform-agnostic: audio
/// goes through an [AudioBackend], file lookup through a [TrackResolver].
///
/// Commands that touch the backend (`playQueue`, `next`, `previous`, `playAt`,
/// `removeAt`, `play`, `pause`, `togglePlay`, `seek`) run one at a time, in call
/// order. `move`, `setShuffle` and `cycleRepeat` are synchronous state edits
/// that never touch the backend.
class PlayerService {
  PlayerService(
    this._backend,
    this._resolver, {
    this._onMissing,
    this._onTrackStarted,
    this._onUnavailable,
    this._network,
    this._onNeedsRuntime,
    this._crossfadeSeconds,
    Random? random,
  }) : _random = random ?? Random() {
    _sub = _backend.states.listen(_onBackendState);
    _errorSub = _backend.errors.listen(_onBackendError);
    final backend = _backend;
    if (backend is Crossfader) {
      _tailSub = (backend as Crossfader).fadeTails.listen((heard) {
        // Fades end in the order they started.
        if (_fadingOut.isEmpty) return;
        _fadeTails.add((track: _fadingOut.removeAt(0), heard: heard));
      });
    }
  }

  /// Past this much progress, "previous" restarts the track instead.
  static const Duration restartThreshold = Duration(seconds: 3);

  static const String noPlayableFilesError = 'No playable files in queue';
  static const String playbackFailedError = 'Playback failed';
  static const String engineFailedError = 'Engine failed on every track';
  static const String tooManyFailuresError = 'Too many songs failed in a row';

  /// [PlayerNotice.reason] for a local track whose file is gone.
  static const String fileMissingReason = 'File missing';

  /// Songs in a row that may fail to start before playback stops.
  static const int maxConsecutiveSkips = 3;

  final AudioBackend _backend;
  final TrackResolver _resolver;
  final Future<void> Function(String trackId)? _onMissing;
  final Future<void> Function(Track track, String? playlistId)? _onTrackStarted;
  final Future<void> Function(String trackId)? _onUnavailable;

  /// Asks the user to install a JavaScript runtime for an age-restricted
  /// song; true once one is installed. Desktop only.
  final Future<bool> Function()? _onNeedsRuntime;

  /// While it reports offline, YouTube songs without a downloaded file that
  /// the user picks are skipped quietly; when the player moves on by itself,
  /// playback stops instead.
  final NetworkStatus? _network;
  final Random _random;

  /// The crossfade setting in seconds, read on each tick; 0 or null is off
  /// (SON-12). Only a [Crossfader] backend fades.
  final int Function()? _crossfadeSeconds;

  final StreamController<PlayerState> _controller =
      StreamController<PlayerState>.broadcast();
  final StreamController<Track> _starts = StreamController<Track>.broadcast();
  late final StreamSubscription<BackendState> _sub;
  late final StreamSubscription<Object> _errorSub;

  PlayerState _state = const PlayerState();

  /// Playing order, and the order before shuffling (removals applied to both).
  final List<_Entry> _queue = [];
  final List<_Entry> _original = [];

  /// Whether the backend currently holds the current track's source.
  bool _loaded = false;

  /// The entry whose source the backend was last given successfully. Unlike
  /// [_currentEntry] it does not follow the index shown while a new queue or
  /// a removal is being started.
  _Entry? _loadedEntry;

  /// Bumped whenever playback starts or stops; lets a stale completion event
  /// be recognised and dropped.
  int _generation = 0;
  bool _wasCompleted = false;
  bool _disposed = false;

  /// Tracks in a row the engine failed on mid-playback, to stop skipping when
  /// the whole queue is unplayable. Reset when something plays to its end or
  /// the user picks what to play.
  int _engineFailures = 0;

  /// Songs in a row that failed to start (see [maxConsecutiveSkips]). Reset by
  /// a successful start or when the user picks what to play.
  int _failedStarts = 0;

  /// Why the last [_tryStart] failed, as a [PlayerNotice.reason].
  String? _lastFailureReason;

  /// Set by [_tryStart] when the song failed only because the device is
  /// offline and it has no downloaded file; it is skipped quietly.
  bool _skipQuietly = false;

  /// Whether [PlayerState.notice] was published after the latest successful
  /// start; that next start keeps it (it explains the jump), the one after
  /// clears it.
  bool _noticeFresh = false;
  Future<void> _tail = Future<void>.value();

  /// Set by [_tryStart] when resolving failed in a way that would fail every
  /// track alike (no network, or yt-dlp itself broken); playback then stops
  /// instead of skipping on.
  Failure? _networkFailure;

  /// The entry that failed with [_networkFailure]; it becomes current so a
  /// later play retries it.
  _Entry? _networkEntry;

  /// True while [_tryStart] resolves a stream for an entry that was already
  /// shown as current; the old track's position ticks are ignored meanwhile.
  bool _resolving = false;

  /// True while the player moves on by itself (a song ended or failed while
  /// playing). Going offline then stops playback instead of skipping songs
  /// that need the network.
  bool _automatic = false;

  /// Where the current song goes on when it is played, while it is one put
  /// back by [restore] that has not been loaded yet; null otherwise.
  Duration? _resumeAt;

  /// The entry whose successor was already prefetched.
  _Entry? _prefetchedFor;

  /// The next song's source, resolved ahead of a fade from [current].
  ({_Entry current, _Entry next, AudioSourceRef source})? _fadeReady;

  /// The (current, next) pair a fade source was last asked for.
  ({_Entry current, _Entry next})? _fadeAsked;
  bool _fadeStarting = false;

  int _queueEpoch = 0;
  int _stateEpoch = 0;

  Stream<PlayerState> get states => _controller.stream;

  /// A song that faded out (SON-12) and how long it played while fading,
  /// after the next one had become current: heard time that the states
  /// stream no longer shows.
  Stream<({Track track, Duration heard})> get fadeTails => _fadeTails.stream;
  final _fadeTails =
      StreamController<({Track track, Duration heard})>.broadcast();
  StreamSubscription<Duration>? _tailSub;
  final List<Track> _fadingOut = [];
  PlayerState get state => _state;

  /// Every successful start of a song: a new queue, next or previous song, a
  /// repeat-one restart or a "previous" restart. Seeking, pausing and
  /// resuming never emit.
  Stream<Track> get trackStarts => _starts.stream;

  /// Changes on every [playQueue] call (synchronously, when it is called), and
  /// never on [addToQueue] or other edits. Lets a caller that built a queue
  /// (radio) tell whether it is still the one playing.
  int get queueEpoch => _queueEpoch;

  /// The [queueEpoch] of the queue in [state]. Lags [queueEpoch] while a
  /// [playQueue] waits behind earlier commands, so a snapshot of [state] and
  /// [stateEpoch] always belong together (the remote host publishes them).
  int get stateEpoch => _stateEpoch;

  /// Whether a song that cannot be played (failing to start or mid-song) is
  /// skipped for the next playable one. When false, only the song asked for
  /// (or reached by the end of the one before) is tried, and a failure stops
  /// playback there with a [PlayerState.notice]; no other song is loaded.
  /// A room guest turns this off while it follows the host.
  bool skipUnplayable = true;

  // --- commands -------------------------------------------------------------

  /// Plays [tracks] from [startIndex] in place of what was played. Songs the
  /// user queued ([addToQueue]) that have not played yet stay, right after
  /// the started one, unless [keepQueued] is false. [addedBy], in step with
  /// [tracks], says who added each (see [PlayerState.addedBy]).
  Future<void> playQueue(
    List<Track> tracks, {
    int startIndex = 0,
    String? sourcePlaylistId,
    List<String?>? addedBy,
    bool keepQueued = true,
  }) {
    final epoch = ++_queueEpoch;
    return _playQueue(
      tracks,
      startIndex,
      sourcePlaylistId,
      epoch,
      addedBy: addedBy,
      keepQueued: keepQueued,
    );
  }

  Future<void> _playQueue(
    List<Track> tracks,
    int startIndex,
    String? sourcePlaylistId,
    int epoch, {
    List<String?>? addedBy,
    bool keepQueued = true,
  }) => _locked(() async {
    _stateEpoch = epoch;
    _engineFailures = 0;
    _failedStarts = 0;
    final entries = _entriesOf(tracks, addedBy);
    final waiting = keepQueued ? _waitingQueued() : const <_Entry>[];
    _original
      ..clear()
      ..addAll(entries);
    _queue.clear();
    if (entries.isEmpty) {
      _emit(
        _state.copyWith(
          queue: const [],
          index: -1,
          sourcePlaylistId: sourcePlaylistId,
        ),
      );
      await _stopBackend();
      _markStopped();
      return;
    }
    var start = startIndex.clamp(0, entries.length - 1);
    final first = entries[start];
    if (_state.shuffle) {
      _queue
        ..add(first)
        ..addAll(_shuffled(entries.where((e) => !identical(e, first))));
      start = 0;
    } else {
      _queue.addAll(entries);
    }
    _insertAfter(first, waiting);
    _emit(
      _state.copyWith(
        queue: _queueTracks(),
        index: start,
        sourcePlaylistId: sourcePlaylistId,
        position: Duration.zero,
        buffered: Duration.zero,
        duration: null,
      ),
    );
    await _startFirstPlayable(_candidates(start, wrap: _wraps));
  });

  /// What plays now, for [restore]; null with an empty queue.
  PlayerSession? get session {
    if (_currentEntry == null) return null;
    final places = Map<_Entry, int>.identity();
    for (var i = 0; i < _queue.length; i++) {
      places[_queue[i]] = i;
    }
    return PlayerSession(
      queue: _state.queue,
      index: _state.index,
      position: _state.position,
      queuedAhead: _queuedAhead,
      unshuffled: _state.shuffle
          ? [for (final e in _original) places[e]!]
          : null,
      sourcePlaylistId: _state.sourcePlaylistId,
    );
  }

  /// Puts [s] back on an empty player, without loading or playing anything:
  /// [play] goes on from its position. Ignored once something is queued.
  Future<void> restore(PlayerSession s) => _locked(() async {
    if (_queue.isNotEmpty || s.index < 0 || s.index >= s.queue.length) return;
    final entries = _entriesOf(s.queue, null);
    for (final e in entries.skip(s.index + 1).take(s.queuedAhead)) {
      e.queued = true;
    }
    final order = s.unshuffled;
    _queue.addAll(entries);
    _original.addAll(
      order == null ? entries : [for (final i in order) entries[i]],
    );
    _resumeAt = s.position;
    _emit(
      _state.copyWith(
        queue: _queueTracks(),
        index: s.index,
        shuffle: order != null,
        position: s.position,
        duration: _durationOf(s.queue[s.index]),
        sourcePlaylistId: s.sourcePlaylistId,
      ),
    );
  });

  /// Queues [tracks] after the current song and the songs queued before them,
  /// so they play next, in the order they were added, before the rest of the
  /// queue that was played. On an empty queue they become the queue, with the
  /// first one current but not started.
  Future<void> addToQueue(
    List<Track> tracks, {
    List<String?>? addedBy,
  }) => _locked(() async {
    if (tracks.isEmpty) return;
    final entries = [
      for (final e in _entriesOf(tracks, addedBy)) e..queued = true,
    ];
    if (_currentEntry == null) {
      _becomeQueue(entries);
      return;
    }
    // In the playing order after the queued songs; in the unshuffled order
    // after the same song, so they keep their place if shuffle is turned off.
    final at = _state.index + 1 + _queuedAhead;
    final o = _original.indexOf(_queue[at - 1]);
    _queue.insertAll(at, entries);
    _original.insertAll(o < 0 ? _original.length : o + 1, entries);
    _queueEdited();
  });

  /// Adds [tracks] at the end of the queue as ordinary queue songs (a
  /// radio's next page), not as songs the user queued: a later [addToQueue]
  /// still goes right after the current song, ahead of them.
  Future<void> appendToQueue(List<Track> tracks, {List<String?>? addedBy}) =>
      _locked(() async {
        if (tracks.isEmpty) return;
        final entries = _entriesOf(tracks, addedBy);
        if (_currentEntry == null) {
          _becomeQueue(entries);
          return;
        }
        _queue.addAll(entries);
        _original.addAll(entries);
        _queueEdited();
      });

  /// Makes [tracks] the queue without touching playback, when the song at
  /// [index] is the current one ([Track.id] alike) and shuffle is off; the
  /// current song keeps playing as [index]. Returns whether it did. Not a new
  /// queue: [queueEpoch] and [stateEpoch] stay.
  Future<bool> replaceQueueAroundCurrent(
    List<Track> tracks,
    int index, {
    List<String?>? addedBy,
  }) async {
    var done = false;
    await _locked(() async {
      final current = _currentEntry;
      if (current == null || _state.shuffle) return;
      if (index < 0 || index >= tracks.length) return;
      if (tracks[index].id != current.track.id) return;
      final fresh = _entriesOf(tracks, addedBy);
      if (addedBy != null && addedBy.length == tracks.length) {
        current.addedBy = addedBy[index];
      }
      final entries = [
        for (var i = 0; i < tracks.length; i++) i == index ? current : fresh[i],
      ];
      _queue
        ..clear()
        ..addAll(entries);
      _original
        ..clear()
        ..addAll(entries);
      _prefetchedFor = null;
      _emit(_state.copyWith(queue: _queueTracks(), index: index));
      done = true;
    });
    return done;
  }

  /// Removes the songs queued with [addToQueue] that wait right after the
  /// current one ([PlayerState.queuedAhead]); the rest of what was played
  /// stays. Playback is not touched.
  Future<void> clearQueued() => _locked(() async {
    final n = _queuedAhead;
    if (n == 0) return;
    final from = _state.index + 1;
    final gone = _queue.sublist(from, from + n).toSet();
    _queue.removeRange(from, from + n);
    _original.removeWhere(gone.contains);
    _queueEdited();
  });

  /// Songs queued with [addToQueue] waiting right after the current one.
  int get _queuedAhead {
    var n = 0;
    for (var i = _state.index + 1; i < _queue.length && _queue[i].queued; i++) {
      n++;
    }
    return n;
  }

  /// The queued songs still to play: those after the current one, and the
  /// current one itself when it was queued and never started (songs queued on
  /// an empty player).
  List<_Entry> _waitingQueued() {
    final current = _currentEntry;
    if (current == null) return const [];
    final i = _state.index;
    return [
      if (current.queued && !identical(current, _loadedEntry)) current,
      ..._queue.sublist(i + 1, i + 1 + _queuedAhead),
    ];
  }

  /// Puts [entries] right after [entry], in both orders.
  void _insertAfter(_Entry entry, List<_Entry> entries) {
    _queue.insertAll(_queue.indexOf(entry) + 1, entries);
    _original.insertAll(_original.indexOf(entry) + 1, entries);
  }

  void _becomeQueue(List<_Entry> entries) {
    _queue
      ..clear()
      ..addAll(entries);
    _original
      ..clear()
      ..addAll(entries);
    _emit(
      _state.copyWith(
        queue: _queueTracks(),
        index: 0,
        position: Duration.zero,
        buffered: Duration.zero,
        duration: _durationOf(entries.first.track),
      ),
    );
  }

  /// Publishes an insertion that left the current song where it was. The
  /// song after it may have changed, so the next prefetch is redone.
  void _queueEdited() {
    _prefetchedFor = null;
    _emit(_state.copyWith(queue: _queueTracks()));
  }

  Future<void> play() => _locked(_playNow);

  Future<void> pause() => _locked(_pauseNow);

  /// Decides inside the lock, so rapid taps alternate instead of repeating.
  Future<void> togglePlay() =>
      _locked(() => _state.playing ? _pauseNow() : _playNow());

  /// Manual next. Ignores repeat-one; at the end of the queue it wraps (repeat
  /// all) or stops (otherwise).
  Future<void> next() => _locked(() {
    _engineFailures = 0;
    _failedStarts = 0;
    return _advance();
  });

  Future<void> previous() => _locked(() async {
    _engineFailures = 0;
    _failedStarts = 0;
    final entry = _currentEntry;
    if (entry == null) return;
    final index = _state.index;
    if (index == 0 || _state.position > restartThreshold) {
      await _restartCurrent(entry);
      return;
    }
    final found = await _startFirstPlayable(
      _candidates(index - 1, step: -1, wrap: false),
      giveUpOnFailure: false,
    );
    if (!found && _networkFailure == null) {
      // Nothing earlier can be played: keep the current track going.
      await _restartCurrent(entry);
    }
  });

  Future<void> seek(Duration d) => _locked(() async {
    if (_resumeAt != null) {
      _resumeAt = d;
      _emit(_state.copyWith(position: d));
      return;
    }
    if (!_loaded) return;
    _wasCompleted = false;
    await _backend.seek(d);
    _emit(_state.copyWith(position: d));
  });

  /// Sets the output gain, clamped to 0..1 (NaN is ignored).
  Future<void> setVolume(double volume) => _locked(() async {
    if (volume.isNaN) return;
    final v = volume.clamp(0.0, 1.0);
    await _backend.setVolume(v);
    _emit(_state.copyWith(volume: v));
  });

  static const double minSpeed = 0.5;
  static const double maxSpeed = 2;

  /// Sets how fast songs play, clamped to [minSpeed]..[maxSpeed] (NaN is
  /// ignored). A Listen together room plays at 1.0 only: its host and guests
  /// set that as they start.
  Future<void> setSpeed(double speed) => _locked(() async {
    if (speed.isNaN) return;
    final s = speed.clamp(minSpeed, maxSpeed);
    if (s == _state.speed) return;
    await _backend.setSpeed(s);
    _emit(_state.copyWith(speed: s));
  });

  Future<void> playAt(int index) => _locked(() => _playAtNow(index));

  /// [playAt], only if the queue is still the one of [epoch] (a
  /// [stateEpoch]) and still holds [id] at [index] when its turn comes.
  /// Returns whether it played.
  Future<bool> playAtIf(int index, String id, int epoch) =>
      _lockedIf(index, id, epoch, () => _playAtNow(index));

  Future<void> _playAtNow(int index) async {
    _engineFailures = 0;
    _failedStarts = 0;
    if (index < 0 || index >= _queue.length) return;
    final current = _state.index;
    final ahead = _queuedAhead;
    var start = index;
    if (ahead > 0 && (index < current || index > current + ahead)) {
      // A jump past the queued songs, or back: they still play next.
      final target = _queue[index];
      final waiting = _queue.sublist(current + 1, current + 1 + ahead);
      _queue.removeWhere(waiting.contains);
      _original.removeWhere(waiting.contains);
      _insertAfter(target, waiting);
      start = _queue.indexOf(target);
      _emit(
        _state.copyWith(
          queue: _queueTracks(),
          index: start,
          position: Duration.zero,
          buffered: Duration.zero,
          duration: _durationOf(target.track),
        ),
      );
    }
    await _startFirstPlayable(_candidates(start, wrap: _wraps));
  }

  Future<void> removeAt(int index) => _locked(() => _removeAtNow(index));

  /// [removeAt], only if the queue is still the one of [epoch] (a
  /// [stateEpoch]) and still holds [id] at [index] when its turn comes.
  /// Returns whether it removed.
  Future<bool> removeAtIf(int index, String id, int epoch) =>
      _lockedIf(index, id, epoch, () => _removeAtNow(index));

  bool _holds(int index, String id, int epoch) =>
      epoch == _stateEpoch &&
      index >= 0 &&
      index < _queue.length &&
      _queue[index].track.id == id;

  Future<bool> _lockedIf(
    int index,
    String id,
    int epoch,
    Future<void> Function() body,
  ) async {
    var held = false;
    await _locked(() async {
      held = _holds(index, id, epoch);
      if (held) await body();
    });
    return held;
  }

  Future<void> _removeAtNow(int index) async {
    if (index < 0 || index >= _queue.length) return;
    _failedStarts = 0;
    final current = _state.index;
    final wasPlaying = _state.playing;
    final removed = _queue.removeAt(index);
    _original.remove(removed);

    if (index != current) {
      _emit(
        _state.copyWith(
          queue: _queueTracks(),
          index: index < current ? current - 1 : current,
        ),
      );
      return;
    }

    if (_queue.isEmpty) {
      _emit(_state.copyWith(queue: const [], index: -1));
      await _stopBackend();
      _markStopped();
      return;
    }
    final atEnd = index >= _queue.length;
    _emit(
      _state.copyWith(
        queue: _queueTracks(),
        index: atEnd ? _queue.length - 1 : index,
      ),
    );
    if (!wasPlaying) {
      // Don't start anything the user didn't ask for; play() loads it.
      await _stopBackend();
      _markStopped();
    } else if (!atEnd) {
      await _startFirstPlayable(_candidates(index, wrap: _wraps));
    } else if (_state.repeat == RepeatMode.all) {
      await _startFirstPlayable(_candidates(0, wrap: true));
    } else {
      await _endOfQueue();
    }
  }

  // --- synchronous state edits ---------------------------------------------

  /// Swaps in a newer copy of [t]'s row (a cover or details that arrived
  /// after it was queued) wherever it is queued. Playback is not touched.
  void updateTrack(Track t) {
    var changed = false;
    for (final e in {..._queue, ..._original}) {
      if (e.track.id == t.id && e.track != t) {
        e.track = t;
        changed = true;
      }
    }
    if (changed) _emit(_state.copyWith(queue: _queueTracks()));
  }

  /// Moves the track at [from] so it ends up at [to]. The current track keeps
  /// playing; only [PlayerState.index] follows it.
  ///
  /// [queued] says whether it lands among the songs the user queued (see
  /// [PlayerState.queuedAhead]) or after them, which the place alone does not
  /// at the border between the two; without it the song stays what it was
  /// there.
  void move(int from, int to, {bool? queued}) {
    final n = _queue.length;
    if (from < 0 || from >= n || to < 0 || to >= n) return;
    if (from == to && queued == null) return;
    _moveNow(from, to, queued);
  }

  /// [move], only if the queue is the one of [epoch] (a [stateEpoch]), holds
  /// [id] at [from] and [to] is in range. Synchronous, so the check and the
  /// edit see the same queue. Returns whether it moved (moving to the same
  /// place counts).
  bool moveIf(int from, int to, String id, int epoch, {bool? queued}) {
    if (!_holds(from, id, epoch) || to < 0 || to >= _queue.length) {
      return false;
    }
    if (from != to || queued != null) _moveNow(from, to, queued);
    return true;
  }

  void _moveNow(int from, int to, bool? queued) {
    final current = _currentEntry;
    final moved = _queue.removeAt(from);
    _queue.insert(to, moved);
    final index = current == null ? -1 : _queue.indexOf(current);
    if (!identical(moved, current)) {
      // The queued songs stay one run right after the current one.
      final afterRun = to == index + 1 || (to > index && _queue[to - 1].queued);
      final beforeRun = to + 1 < _queue.length && _queue[to + 1].queued;
      moved.queued = afterRun && (beforeRun || (queued ?? moved.queued));
    }
    _emit(_state.copyWith(queue: _queueTracks(), index: index));
  }

  void setShuffle(bool on) {
    if (on == _state.shuffle) return;
    final current = _currentEntry;
    if (on) {
      _original
        ..clear()
        ..addAll(_queue);
      if (current != null) {
        // Songs queued to play next stay next.
        final i = _state.index;
        final ahead = _queue.sublist(i + 1, i + 1 + _queuedAhead);
        final rest = _shuffled(
          _queue.where((e) => !identical(e, current) && !ahead.contains(e)),
        );
        _queue
          ..clear()
          ..add(current)
          ..addAll(ahead)
          ..addAll(rest);
      }
    } else {
      _queue
        ..clear()
        ..addAll(_original);
    }
    _emit(
      _state.copyWith(
        shuffle: on,
        queue: _queueTracks(),
        index: current == null ? -1 : _queue.indexOf(current),
      ),
    );
  }

  void setRepeat(RepeatMode mode) => _emit(_state.copyWith(repeat: mode));

  void cycleRepeat() {
    final next = switch (_state.repeat) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    _emit(_state.copyWith(repeat: next));
  }

  /// Stops the player and releases the backend.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _tail;
    await _sub.cancel();
    await _errorSub.cancel();
    await _tailSub?.cancel();
    await _fadeTails.close();
    await _controller.close();
    await _starts.close();
    await _backend.dispose();
  }

  // --- internals ------------------------------------------------------------

  bool get _wraps => _state.repeat == RepeatMode.all;

  _Entry? get _currentEntry {
    final i = _state.index;
    return i >= 0 && i < _queue.length ? _queue[i] : null;
  }

  List<Track> _queueTracks() =>
      List<Track>.unmodifiable([for (final e in _queue) e.track]);

  List<_Entry> _shuffled(Iterable<_Entry> entries) =>
      entries.toList()..shuffle(_random);

  void _emit(PlayerState s) {
    // Every queue published is built from [_queue]: its tags go with it.
    if (!identical(s.queue, _state.queue)) {
      s = s.copyWith(
        addedBy: List<String?>.unmodifiable([
          for (final e in _queue) e.addedBy,
        ]),
      );
    }
    final indexMoved = s.index != _state.index;
    final queueChanged = !identical(s.queue, _state.queue);
    _state = s;
    if (queueChanged || indexMoved) {
      s = _state = s.copyWith(queuedAhead: _queuedAhead);
    }
    if (!_controller.isClosed) _controller.add(s);
  }

  /// Runs [body] after every previously queued command has finished.
  Future<void> _locked(Future<void> Function() body) {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return previous
        .then((_) async {
          if (_disposed) return;
          await body();
        })
        .whenComplete(done.complete);
  }

  /// Queue entries to try, starting at [start] and moving by [step]; each entry
  /// at most once, wrapping around only when [wrap] is set.
  List<_Entry> _candidates(int start, {int step = 1, required bool wrap}) {
    final n = _queue.length;
    final out = <_Entry>[];
    for (var k = 0; k < n; k++) {
      var pos = start + step * k;
      if (pos < 0 || pos >= n) {
        if (!wrap) break;
        pos = ((pos % n) + n) % n;
      }
      out.add(_queue[pos]);
    }
    return out;
  }

  /// Starts the first entry of [candidates] that can be played. Missing files
  /// are reported through `onMissing`, and every skipped song is published as
  /// a [PlayerState.notice]. A song starts at [from]. Stops after [maxConsecutiveSkips] failed starts in
  /// a row. If none can be played, either gives up (stop + error) or just
  /// reports failure.
  Future<bool> _startFirstPlayable(
    List<_Entry> tried, {
    bool giveUpOnFailure = true,
    Duration from = Duration.zero,
  }) async {
    final candidates = skipUnplayable || tried.length < 2
        ? tried
        : tried.sublist(0, 1);
    // A new attempt starts clean, so failing again is a new error to show.
    if (_state.error != null) _emit(_state.copyWith(error: null));
    _networkFailure = null;
    final shownIndex = _state.index;
    _Entry? lastFailed;
    String? lastReason;
    // The latest skip; published before the next try, or with the final stop.
    PlayerNotice? pending;
    var capped = false;
    for (final entry in candidates) {
      if (_failedStarts >= maxConsecutiveSkips) {
        capped = true;
        break;
      }
      if (pending != null) {
        _publishNotice(pending);
        pending = null;
      }
      // Only the song the user picked may ask to install the runtime, not
      // the ones a skip lands on after it.
      if (await _tryStart(
        entry,
        mayAsk: identical(entry, candidates.first),
        from: from,
      )) {
        return true;
      }
      if (await _haltOnNetworkFailure()) return false;
      final reason = _lastFailureReason ?? playbackFailedError;
      AppLog.w('Skipping ${entry.track.id}: $reason');
      lastFailed = entry;
      lastReason = reason;
      // Songs already known to be unavailable, and undownloaded YouTube songs
      // while offline, are skipped quietly, outside the cap.
      if (!entry.track.unavailable && !_skipQuietly) {
        _failedStarts++;
        pending = PlayerNotice(trackTitle: entry.track.title, reason: reason);
      }
    }
    if (!giveUpOnFailure) {
      if (pending != null) _publishNotice(pending);
      if (_state.index != shownIndex) {
        // A YouTube candidate was shown while it resolved; nothing started, so
        // the previous track is still the current one.
        _emit(_state.copyWith(index: shownIndex, buffering: false));
      }
      return false;
    }
    await _stopBackend();
    _markStopped();
    final String error;
    if (capped) {
      AppLog.w('Stopping: $maxConsecutiveSkips songs in a row failed');
      error = tooManyFailuresError;
    } else if (lastFailed?.track.source == 'yt' && lastReason != null) {
      error = lastReason;
    } else {
      error = noPlayableFilesError;
    }
    final lastEntry =
        lastFailed ?? (candidates.isEmpty ? null : candidates.last);
    final last = lastEntry == null ? -1 : _queue.indexOf(lastEntry);
    if (pending != null) _noticeFresh = true;
    _emit(
      _state.copyWith(
        error: error,
        index: last < 0 ? null : last,
        notice: pending ?? _state.notice,
      ),
    );
    return false;
  }

  void _publishNotice(PlayerNotice notice) {
    _noticeFresh = true;
    _emit(_state.copyWith(notice: notice));
  }

  Future<void> _playNow() async {
    final entry = _currentEntry;
    if (entry == null) return;
    if (!_loaded) {
      _failedStarts = 0;
      final from = _resumeAt;
      final started = await _startFirstPlayable([
        entry,
      ], from: from ?? Duration.zero);
      if (!started && from != null) {
        // Say, offline: the next try goes on from there too.
        _resumeAt = from;
        _emit(_state.copyWith(position: from));
      }
      return;
    }
    _wasCompleted = false;
    await _backend.play();
    _emit(_state.copyWith(playing: true));
  }

  Future<void> _pauseNow() async {
    if (!_loaded) return;
    await _backend.pause();
    _emit(_state.copyWith(playing: false));
  }

  /// Stops playback with the network failure's message, if [_tryStart] saw one.
  Future<bool> _haltOnNetworkFailure() async {
    final failure = _networkFailure;
    if (failure == null) return false;
    await _stopBackend();
    _markStopped();
    final i = _networkEntry == null ? -1 : _queue.indexOf(_networkEntry!);
    _emit(_state.copyWith(error: failure.message, index: i < 0 ? null : i));
    return true;
  }

  /// yt-dlp failures that would hit every YouTube track alike.
  static bool _haltsQueue(Failure f) => switch (ytErrorKindOf(f)) {
    YtErrorKind.extractor ||
    YtErrorKind.missingBinary ||
    YtErrorKind.unknown => true,
    _ => false,
  };

  Future<bool> _tryStart(
    _Entry entry, {
    bool report = true,
    bool mayAsk = false,
    Duration from = Duration.zero,
  }) async {
    final track = entry.track;
    _resumeAt = null;
    _prefetchedFor = null;
    _lastFailureReason = null;
    _skipQuietly = false;
    if (track.source == 'yt' && !track.unavailable) {
      if (_loaded && !identical(_loadedEntry, entry)) {
        // Silence the old track first, or it is heard under the new title.
        _loaded = false;
        await _pauseBackend();
      }
      // Resolving a stream can take seconds: show the target right away.
      final index = _queue.indexOf(entry);
      if (index >= 0) {
        _emit(
          _state.copyWith(
            index: index,
            position: from,
            buffered: Duration.zero,
            buffering: true,
            duration: _durationOf(track),
          ),
        );
      }
    }
    Result<AudioSourceRef> resolved;
    _resolving = true;
    try {
      resolved = await _resolver.resolve(track);
      if (mayAsk && await _installedRuntimeFor(track, resolved)) {
        resolved = await _resolver.resolve(track);
      }
    } catch (e, s) {
      AppLog.w('Resolving ${track.id} failed', e, s);
      _lastFailureReason = playbackFailedError;
      return false;
    } finally {
      _resolving = false;
    }
    switch (resolved) {
      case Err(:final failure):
        _lastFailureReason =
            track.source != 'yt' && failure.kind == FailureKind.notFound
            ? fileMissingReason
            : failure.message;
        if (!_automatic &&
            track.source == 'yt' &&
            failure.kind == FailureKind.network &&
            await _isOffline()) {
          // The user picked it while offline and it is not downloaded: later
          // songs may be downloaded.
          _skipQuietly = true;
        } else if (failure.kind == FailureKind.network ||
            (track.source == 'yt' && _haltsQueue(failure))) {
          AppLog.w('Cannot play ${track.id}: ${failure.message}');
          _networkFailure = failure;
          _networkEntry = entry;
        } else if (failure.kind == FailureKind.notFound) {
          if (track.source == 'yt') {
            await _reportUnavailable(track.id);
          } else {
            await _reportMissing(track.id);
          }
        } else {
          AppLog.w('Cannot play ${track.id}: ${failure.message}');
        }
        return false;
      case Ok(:final value):
        final index = _queue.indexOf(entry);
        if (index < 0) {
          _lastFailureReason = playbackFailedError;
          return false;
        }
        _loaded = false; // the backend's contents are undefined from here on
        _wasCompleted = false;
        _emit(
          _state.copyWith(
            index: index,
            position: from,
            buffered: Duration.zero,
            buffering: false,
            duration: _durationOf(track),
          ),
        );
        try {
          await _backend.setSource(value);
          if (from > Duration.zero) await _backend.seek(from);
          await _backend.play();
        } catch (e, s) {
          AppLog.w('Backend failed to play ${track.id}', e, s);
          // Usually an expired or IP-bound stream URL (HTTP 403).
          if (await _retryWithFreshStream(entry, report: report, from: from)) {
            return true;
          }
          _lastFailureReason ??= playbackFailedError;
          return false;
        }
        _loaded = true;
        _loadedEntry = entry;
        _generation++;
        _failedStarts = 0;
        final keepNotice = _noticeFresh;
        _noticeFresh = false;
        _emit(
          _state.copyWith(
            playing: true,
            error: null,
            notice: keepNotice ? _state.notice : null,
          ),
        );
        if (report) await _reportStarted(track);
        return true;
    }
  }

  /// Re-resolves a YouTube [entry] once with its cached stream URL dropped
  /// (it may have expired or be bound to an old IP). False when the entry is
  /// not a YouTube track, was already retried, or failed again.
  Future<bool> _retryWithFreshStream(
    _Entry entry, {
    required bool report,
    Duration from = Duration.zero,
  }) async {
    if (entry.track.source != 'yt' || entry.engineRetried) return false;
    entry.engineRetried = true;
    _resolver.invalidate(entry.track);
    _networkFailure = null;
    return _tryStart(entry, report: report, from: from);
  }

  Future<bool> _isOffline() async {
    final network = _network;
    if (network == null) return false;
    try {
      return await network.current() == NetworkKind.offline;
    } catch (e, s) {
      AppLog.w('Reading the network status failed', e, s);
      return false;
    }
  }

  Duration? _durationOf(Track t) =>
      t.durationMs > 0 ? Duration(milliseconds: t.durationMs) : null;

  Future<void> _reportMissing(String trackId) async {
    try {
      await _onMissing?.call(trackId);
    } catch (e, s) {
      AppLog.e('onMissing failed for $trackId', e, s);
    }
  }

  /// For a song the user picked that needs yt-dlp's JavaScript runtime:
  /// whether they had it installed just now (so it is worth one more try).
  /// Songs reached by queue advance never ask.
  Future<bool> _installedRuntimeFor(
    Track track,
    Result<AudioSourceRef> resolved,
  ) async {
    final ask = _onNeedsRuntime;
    if (ask == null || _automatic || resolved is! Err<AudioSourceRef>) {
      return false;
    }
    if (ytErrorKindOf(resolved.failure) != YtErrorKind.needsRuntime) {
      return false;
    }
    try {
      return await ask();
    } catch (e, s) {
      AppLog.e('Asking to install the runtime failed for ${track.id}', e, s);
      return false;
    }
  }

  Future<void> _reportUnavailable(String trackId) async {
    try {
      await _onUnavailable?.call(trackId);
    } catch (e, s) {
      AppLog.e('onUnavailable failed for $trackId', e, s);
    }
  }

  Future<void> _reportStarted(Track track) async {
    // A new start of a song plans its own fade, even into the same next song.
    _fadeAsked = null;
    _fadeReady = null;
    _emitStart(track);
    try {
      await _onTrackStarted?.call(track, _state.sourcePlaylistId);
    } catch (e, s) {
      AppLog.e('onTrackStarted failed for ${track.id}', e, s);
    }
  }

  Future<void> _pauseBackend() async {
    try {
      await _backend.pause();
    } catch (e, s) {
      AppLog.w('Backend pause failed', e, s);
    }
  }

  Future<void> _stopBackend() async {
    try {
      await _backend.stop();
    } catch (e, s) {
      AppLog.w('Backend stop failed', e, s);
    }
  }

  void _markStopped() {
    _loaded = false;
    _loadedEntry = null;
    _resumeAt = null;
    _wasCompleted = false;
    _generation++;
    _emit(
      _state.copyWith(
        playing: false,
        buffering: false,
        position: Duration.zero,
        buffered: Duration.zero,
      ),
    );
  }

  /// Moves on after the current track ended or was skipped: next track, wrap
  /// (repeat all) or stop (repeat off).
  Future<void> _advance() async {
    if (_queue.isEmpty) return;
    final next = _state.index + 1;
    if (next < _queue.length) {
      await _startFirstPlayable(_candidates(next, wrap: _wraps));
    } else if (_wraps) {
      await _startFirstPlayable(_candidates(0, wrap: true));
    } else {
      await _endOfQueue();
    }
  }

  Future<void> _endOfQueue() async {
    await _stopBackend();
    _markStopped();
  }

  /// Back to the start of [entry]: a seek if it is loaded, a fresh load if not.
  Future<void> _restartCurrent(_Entry entry) async {
    if (!_loaded) {
      await _startFirstPlayable([entry]);
      return;
    }
    _wasCompleted = false;
    await _backend.seek(Duration.zero);
    _emit(_state.copyWith(position: Duration.zero));
    _emitStart(entry.track);
  }

  void _emitStart(Track track) {
    if (!_starts.isClosed) _starts.add(track);
  }

  // --- backend events -------------------------------------------------------

  void _onBackendState(BackendState s) {
    if (_disposed) return;
    final completedNow = s.completed && !_wasCompleted;
    _wasCompleted = s.completed;
    // The previous track's ticks would overwrite the resolving one's state.
    // Nor does an idle engine know where a restored song was.
    if (_resolving || _resumeAt != null) return;
    _emit(
      _state.copyWith(
        position: s.position,
        buffered: s.buffered,
        buffering: s.buffering,
        duration: s.duration ?? _currentDuration(),
      ),
    );
    _maybePrefetch();
    if (!completedNow) _maybeCrossfade();
    if (completedNow && _loaded) {
      // Only streams die mid-song; a local VBR file can report too long a
      // duration and still have played to its real end.
      final duration = _state.current?.source == 'yt'
          ? s.duration ?? _currentDuration()
          : null;
      if (duration != null && s.position < duration - earlyEndMargin) {
        // A stream that died mid-song: the engine reports it as finished.
        _onBackendError(
          'Ended early at ${s.position.inSeconds}s of ${duration.inSeconds}s',
        );
        return;
      }
      final generation = _generation;
      _locked(() => _handleCompleted(generation))
          .catchError((Object e, StackTrace st) {
            AppLog.e('Handling track completion failed', e, st);
          });
    }
  }

  static const Duration prefetchLead = Duration(seconds: 20);

  /// A completion further than this from the end counts as an engine error.
  static const Duration earlyEndMargin = Duration(seconds: 5);

  /// Warms the next track's stream once the current one is nearly over.
  void _maybePrefetch() {
    final entry = _currentEntry;
    final duration = _state.duration;
    if (entry == null ||
        duration == null ||
        !_state.playing ||
        !_loaded ||
        identical(_prefetchedFor, entry) ||
        duration - _state.position > prefetchLead) {
      return;
    }
    _prefetchedFor = entry;
    if (_state.repeat == RepeatMode.one) return;
    final next = _nextAfter(entry);
    if (next == null) return;
    _resolver.prefetch(next.track).catchError((Object e, StackTrace st) {
      AppLog.w('Prefetching ${next.track.id} failed', e, st);
    });
  }

  /// What `_advance` would start after [entry]: the same order, minus songs
  /// known unplayable. Null at the end of the queue.
  _Entry? _nextAfter(_Entry entry) {
    for (final c in _candidates(_state.index + 1, wrap: _wraps)) {
      if (identical(c, entry)) return null;
      if (!c.track.unavailable) return c;
    }
    return null;
  }

  /// How long before a fade its next song is resolved (the prefetch has
  /// usually made that instant).
  static const Duration fadePrepareLead = Duration(seconds: 2);

  /// Starts a crossfade when the playing song nears its natural end with
  /// another song after it (SON-12). Resolves that song first, a little
  /// ahead; if it isn't ready by the fade point, the song just plays out.
  void _maybeCrossfade() {
    final backend = _backend;
    final crossfader = backend is Crossfader ? backend as Crossfader : null;
    final seconds = _crossfadeSeconds?.call() ?? 0;
    final entry = _currentEntry;
    final duration = _state.duration;
    if (seconds <= 0 ||
        crossfader == null ||
        crossfader.fading ||
        _fadeStarting ||
        entry == null ||
        duration == null ||
        !_state.playing ||
        !_loaded ||
        _resolving ||
        _state.repeat == RepeatMode.one) {
      return;
    }
    final next = _nextAfter(entry);
    if (next == null) return;
    final fade = fadeLength(seconds, duration, _durationOf(next.track));
    if (fade == null) return;
    final left = duration - _state.position;
    if (left > fade + fadePrepareLead) return;
    final ready = _fadeReady;
    if (ready == null ||
        !identical(ready.current, entry) ||
        !identical(ready.next, next)) {
      final asked = _fadeAsked;
      if (asked == null ||
          !identical(asked.current, entry) ||
          !identical(asked.next, next)) {
        _fadeAsked = (current: entry, next: next);
        unawaited(_prepareFade(entry, next));
      }
      return;
    }
    if (left > fade) return;
    _fadeReady = null;
    _fadeStarting = true;
    final generation = _generation;
    _locked(
          () => _crossfadeInto(
            generation,
            entry,
            next,
            ready.source,
            left < fade ? left : fade,
          ),
        )
        .catchError((Object e, StackTrace st) {
          AppLog.e('Starting a crossfade failed', e, st);
        })
        .whenComplete(() => _fadeStarting = false);
  }

  Future<void> _prepareFade(_Entry current, _Entry next) async {
    try {
      final r = await _resolver.resolve(next.track);
      if (r case Ok(:final value) when identical(_currentEntry, current)) {
        _fadeReady = (current: current, next: next, source: value);
      }
    } catch (e, st) {
      AppLog.w('Resolving ${next.track.id} for a crossfade failed', e, st);
    }
  }

  /// Fades from [current] into [next]: from here on [next] is the current
  /// song everywhere, as if `_tryStart` had started it.
  Future<void> _crossfadeInto(
    int generation,
    _Entry current,
    _Entry next,
    AudioSourceRef source,
    Duration fade,
  ) async {
    // The user (or a queue edit) moved on since the fade was planned.
    if (generation != _generation ||
        !_loaded ||
        !identical(_currentEntry, current)) {
      return;
    }
    final index = _queue.indexOf(next);
    if (index < 0) return;
    try {
      _fadingOut.add(current.track);
      await (_backend as Crossfader).crossfadeTo(source, fade);
    } catch (e, st) {
      _fadingOut.remove(current.track);
      // The current song plays on to its end, the normal way.
      AppLog.w('Crossfading into ${next.track.id} failed', e, st);
      return;
    }
    _engineFailures = 0;
    _failedStarts = 0;
    _wasCompleted = false;
    _prefetchedFor = null;
    _loadedEntry = next;
    _generation++;
    _emit(
      _state.copyWith(
        index: index,
        position: Duration.zero,
        buffered: Duration.zero,
        buffering: false,
        duration: _durationOf(next.track),
        playing: true,
        error: null,
      ),
    );
    await _reportStarted(next.track);
  }

  Duration? _currentDuration() {
    final t = _state.current;
    return t == null ? null : _durationOf(t);
  }

  /// The engine failed while playing the current track: log it, then move on
  /// as if the track had ended (next playable track, wrap, or stop).
  void _onBackendError(Object error) {
    if (_disposed) return;
    final entry = _currentEntry;
    if (entry == null) return;
    // An error from a source that was replaced since is not this track's.
    final generation = _generation;
    _locked(
      () => _whileAutomatic(() async {
        // Stopped, or the user already moved on since this was reported.
        if (generation != _generation ||
            !_loaded ||
            !identical(_currentEntry, entry)) {
          return;
        }
        AppLog.w('Playback of ${entry.track.id} failed: $error');
        var reason = playbackFailedError;
        if (entry.track.source == 'yt' && !entry.engineRetried) {
          // The stream URL may have expired: fetch a fresh one, once per entry.
          if (await _retryWithFreshStream(entry, report: false)) return;
          if (await _haltOnNetworkFailure()) return;
          reason = _lastFailureReason ?? reason;
          _failedStarts++;
        }
        AppLog.w('Skipping ${entry.track.id}: $reason');
        final notice = PlayerNotice(
          trackTitle: entry.track.title,
          reason: reason,
        );
        if (!skipUnplayable || ++_engineFailures >= _queue.length) {
          await _stopBackend();
          _markStopped();
          _noticeFresh = true;
          _emit(
            _state.copyWith(
              error: skipUnplayable ? engineFailedError : playbackFailedError,
              notice: notice,
            ),
          );
          return;
        }
        _publishNotice(notice);
        await _advance();
        if (!_state.playing && _state.error == null) {
          _emit(_state.copyWith(error: playbackFailedError));
        }
      }),
    ).catchError((Object e, StackTrace st) {
      AppLog.e('Handling a playback error failed', e, st);
    });
  }

  Future<void> _handleCompleted(int generation) async {
    // The user (or a queue edit) already moved on since this was reported.
    if (generation != _generation || !_loaded) return;
    _engineFailures = 0;
    final track = _state.current;
    if (_state.repeat == RepeatMode.one && track != null) {
      _wasCompleted = false;
      await _backend.seek(Duration.zero);
      await _backend.play();
      _generation++;
      _emit(_state.copyWith(position: Duration.zero, playing: true));
      await _reportStarted(track);
      return;
    }
    await _whileAutomatic(_advance);
  }

  Future<void> _whileAutomatic(Future<void> Function() body) async {
    _automatic = true;
    try {
      await body();
    } finally {
      _automatic = false;
    }
  }
}
