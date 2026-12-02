import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:songies/data/database.dart';
import 'package:songies/core/log.dart';
import 'package:songies/library/art_cache.dart';
import 'package:songies/library/library_repository.dart';
import 'package:songies/player/media_library.dart';
import 'package:songies/player/player_inputs.dart';
import 'package:songies/player/player_service.dart';

/// Bridges [PlayerService] to the platform media session: the Android
/// notification, lock screen and headset buttons, and Linux MPRIS (through
/// `audio_service_mpris`). With a [MediaLibrary] it also answers browsing
/// (SON-24): a watch's media controller lists the playlists and recently
/// played songs and plays from them.
///
/// It only mirrors [PlayerService.states] and forwards commands to the
/// service, so the service stays the owner of the playing flag.
class SongiesAudioHandler extends BaseAudioHandler with SeekHandler {
  SongiesAudioHandler(
    this._player,
    this._art, {
    this.idleStop = const Duration(minutes: 10),
    this.publishProgress = false,
    PlayerInputs? inputs,
    this.library,
    Random? random,
  }) : _random = random ?? Random() {
    _inputs = inputs ?? PlayerInputs(_player);
    _sub = _player.states.listen(_onState);
    _onState(_player.state);
  }

  /// What browsing lists; without it there is nothing to browse.
  final MediaLibrary? library;

  /// Where a Shuffle item starts.
  final Random _random;

  /// How many recently played songs browsing lists.
  static const int recentCount = 50;

  /// How long playback may stay paused before the session is released.
  final Duration idleStop;

  /// Also republish [playbackState] each time the position has moved by
  /// [_seekJump] since the last publish, driven by the position events the
  /// player already emits (no timer). Needed where the platform plugin does not
  /// project the position itself: Linux MPRIS reports the last published
  /// position verbatim. Android's MediaSession projects it, so it stays off.
  final bool publishProgress;

  static const String shuffleAction = 'shuffle';
  static const String repeatAction = 'repeat';

  /// A position update this far from where the last one projects to counts as
  /// a seek and is always published. Without [publishProgress], ordinary
  /// progress is left to the platform (Android projects it from the clock).
  static const Duration _seekJump = Duration(seconds: 1);

  final PlayerService _player;

  /// Where the session's buttons go (the room, while a guest).
  late final PlayerInputs _inputs;
  final ArtCache _art;
  late final StreamSubscription<PlayerState> _sub;

  /// The only timer: runs while paused, cancelled on play.
  Timer? _idleTimer;

  /// True after [stop]/the idle timeout until playback starts again; the
  /// session then stays idle even if the paused player changes.
  bool _released = false;
  bool _wasPlaying = false;

  (AudioProcessingState, bool, int, bool, RepeatMode, double)? _lastKey;
  (String, Duration?, String?)? _lastItemKey;

  /// Stops listening and cancels the idle timer.
  void dispose() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _sub.cancel();
  }

  // --- PlayerService -> media session --------------------------------------

  void _onState(PlayerState s) {
    _publishMediaItem(s);
    _updateIdleTimer(s);
    _publishPlaybackState(s);
  }

  void _publishMediaItem(PlayerState s) {
    final track = s.current;
    final duration = track == null ? null : s.duration ?? _durationOf(track);
    final key = track == null ? null : (track.id, duration, track.artworkRef);
    if (key == _lastItemKey) return;
    _lastItemKey = key;
    if (track == null) {
      mediaItem.add(null);
      return;
    }
    final ref = track.artworkRef;
    mediaItem.add(
      MediaItem(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: duration,
        artUri: ref == null ? null : Uri.file(_art.fileFor(ref).path),
      ),
    );
  }

  Duration? _durationOf(Track t) =>
      t.durationMs > 0 ? Duration(milliseconds: t.durationMs) : null;

  void _updateIdleTimer(PlayerState s) {
    final startedPlaying = s.playing && !_wasPlaying;
    _wasPlaying = s.playing;
    if (s.current == null) {
      _idleTimer?.cancel();
      _idleTimer = null;
      _released = false;
    } else if (s.playing) {
      _idleTimer?.cancel();
      _idleTimer = null;
      // Only a real pause -> play transition brings a released session back;
      // a stale "playing" snapshot arriving after stop() must not.
      if (startedPlaying) _released = false;
    } else if (_idleTimer == null && !_released) {
      _idleTimer = Timer(idleStop, () {
        _idleTimer = null;
        stop();
      });
    }
  }

  void _publishPlaybackState(PlayerState s) {
    if (_released) return;
    final processing = s.current == null
        ? AudioProcessingState.idle
        : s.buffering
        ? AudioProcessingState.buffering
        : AudioProcessingState.ready;
    final key = (processing, s.playing, s.index, s.shuffle, s.repeat, s.speed);
    final previous = playbackState.value;
    final jumped = (s.position - previous.position).abs() > _seekJump;
    final advanced =
        publishProgress &&
        (s.position - previous.updatePosition).abs() >= _seekJump;
    if (key == _lastKey && !jumped && !advanced) return;
    _lastKey = key;

    playbackState.add(
      PlaybackState(
        processingState: processing,
        playing: s.playing,
        controls: s.current == null ? const [] : _controls(s),
        androidCompactActionIndices: const [0, 1, 2],
        systemActions: const {MediaAction.seek},
        updatePosition: s.position,
        speed: s.speed,
        queueIndex: s.index < 0 ? null : s.index,
        shuffleMode: s.shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        repeatMode: switch (s.repeat) {
          RepeatMode.off => AudioServiceRepeatMode.none,
          RepeatMode.all => AudioServiceRepeatMode.all,
          RepeatMode.one => AudioServiceRepeatMode.one,
        },
      ),
    );
  }

  List<MediaControl> _controls(PlayerState s) => [
    MediaControl.skipToPrevious,
    s.playing ? MediaControl.pause : MediaControl.play,
    MediaControl.skipToNext,
    MediaControl.custom(
      androidIcon: s.shuffle ? 'drawable/ic_shuffle_on' : 'drawable/ic_shuffle',
      label: 'Shuffle',
      name: shuffleAction,
    ),
    MediaControl.custom(
      androidIcon: switch (s.repeat) {
        RepeatMode.off => 'drawable/ic_repeat',
        RepeatMode.all => 'drawable/ic_repeat_on',
        RepeatMode.one => 'drawable/ic_repeat_one_on',
      },
      label: 'Repeat',
      name: repeatAction,
    ),
  ];

  // --- media session -> PlayerService --------------------------------------

  /// Play. With nothing loaded (a watch or car pressing Play before the app
  /// has played anything), resumes the most recently played song, with the
  /// recently played list as the queue.
  @override
  Future<void> play() async {
    final library = this.library;
    if (_player.state.current != null ||
        library == null ||
        _inputs.room != null) {
      return _inputs.play();
    }
    try {
      final tracks = [
        for (final t in await library.recentTracks(recentCount))
          if (!t.unavailable) t,
      ];
      if (tracks.isNotEmpty) await _inputs.playQueue(tracks);
    } catch (e, s) {
      AppLog.w('media session: resuming the last song failed', e, s);
    }
  }

  @override
  Future<void> pause() => _inputs.pause();

  @override
  Future<void> skipToNext() => _inputs.next();

  @override
  Future<void> skipToPrevious() => _inputs.previous();

  @override
  Future<void> seek(Duration position) => _inputs.seek(position);

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case shuffleAction:
        await _inputs.toggleShuffle();
      case repeatAction:
        await _inputs.cycleRepeat();
    }
  }

  // --- browsing (SON-24) ---------------------------------------------------

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    final library = this.library;
    if (library == null) return const [];
    try {
      if (parentMediaId == AudioService.browsableRootId) {
        return const [
          MediaItem(
            id: MediaIds.playlists,
            title: 'Playlists',
            playable: false,
          ),
          MediaItem(
            id: MediaIds.recent,
            title: 'Recently played',
            playable: false,
          ),
        ];
      }
      if (parentMediaId == AudioService.recentRootId) {
        // Android's "resume" card: the song that is (or was last) loaded.
        final item = mediaItem.value;
        return item == null ? const [] : [item];
      }
      if (parentMediaId == MediaIds.playlists) {
        return [
          for (final p in await library.playlists())
            MediaItem(
              id: MediaIds.playlist(p.id),
              title: p.name,
              album: p.trackCount == 1 ? '1 song' : '${p.trackCount} songs',
              playable: false,
            ),
        ];
      }
      if (parentMediaId == MediaIds.recent) {
        return [
          for (final t in await library.recentTracks(recentCount))
            if (!t.unavailable) _songItem(MediaIds.recentSong(t.id), t),
        ];
      }
      if (MediaIds.parse(parentMediaId) case ('playlist', [final playlistId])) {
        final rows = _playable(await library.playlistTracks(playlistId));
        if (rows.isEmpty) return const [];
        return [
          MediaItem(id: MediaIds.shuffle(playlistId), title: 'Shuffle'),
          for (final r in rows)
            _songItem(MediaIds.entry(playlistId, r.entryId), r.track),
        ];
      }
    } catch (e, s) {
      AppLog.w('media browse: listing $parentMediaId failed', e, s);
    }
    return const [];
  }

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    final children = await getChildren(_parentOf(mediaId));
    return children.where((i) => i.id == mediaId).firstOrNull;
  }

  /// The folder [mediaId] is listed in.
  static String _parentOf(String mediaId) => switch (MediaIds.parse(mediaId)) {
    ('shuffle', [final pl]) => MediaIds.playlist(pl),
    ('entry', [final pl, _]) => MediaIds.playlist(pl),
    ('recent', _) => MediaIds.recent,
    ('playlist', _) => MediaIds.playlists,
    _ => AudioService.browsableRootId,
  };

  /// A tapped item: plays its list from it, as tapping it in the app would
  /// (through [PlayerInputs], so a room guest asks the host).
  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    final library = this.library;
    if (library == null) return;
    try {
      switch (MediaIds.parse(mediaId)) {
        case ('shuffle', [final playlistId]):
          final tracks = [
            for (final r in _playable(await library.playlistTracks(playlistId)))
              r.track,
          ];
          if (tracks.isEmpty) return;
          if (_inputs.room == null) _player.setShuffle(true);
          await _inputs.playQueue(
            tracks,
            startIndex: _random.nextInt(tracks.length),
            sourcePlaylistId: playlistId,
          );
        case ('entry', [final playlistId, final entryId]):
          final rows = _playable(await library.playlistTracks(playlistId));
          final index = rows.indexWhere((r) => r.entryId == entryId);
          if (index < 0) return;
          await _inputs.playQueue(
            [for (final r in rows) r.track],
            startIndex: index,
            sourcePlaylistId: playlistId,
          );
        case ('recent', [final trackId]):
          final tracks = [
            for (final t in await library.recentTracks(recentCount))
              if (!t.unavailable) t,
          ];
          final index = tracks.indexWhere((t) => t.id == trackId);
          if (index < 0) return;
          await _inputs.playQueue(tracks, startIndex: index);
        default:
          AppLog.w('media browse: nothing to play for $mediaId');
      }
    } catch (e, s) {
      AppLog.w('media browse: playing $mediaId failed', e, s);
    }
  }

  /// The rows that can play here: not a missing file, not unavailable.
  static List<PlaylistTrack> _playable(List<PlaylistTrack> rows) => [
    for (final r in rows)
      if (!r.fileMissing && !r.track.unavailable) r,
  ];

  MediaItem _songItem(String id, Track t) => MediaItem(
    id: id,
    title: t.title,
    artist: t.artist,
    album: t.album,
    duration: _durationOf(t),
  );

  /// Pauses and releases the media session (ends the Android foreground
  /// service, so the notification can be dismissed). The queue is kept: the
  /// user can resume from the app, which brings the session back. When the
  /// pause is not taken (a room guest whose role may not pause), the music
  /// plays on and the session stays as it is.
  @override
  Future<void> stop() async {
    _idleTimer?.cancel();
    _idleTimer = null;
    _released = true;
    _lastKey = null;
    if (_player.state.playing) {
      await _inputs.pause();
      if (_player.state.playing) {
        _released = false;
        _publishPlaybackState(_player.state);
        return;
      }
    }
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.idle,
        playing: false,
      ),
    );
  }
}
