import 'dart:math';

import '../core/log.dart';
import '../data/database.dart';
import '../library/library_repository.dart';
import '../library/play_history_repository.dart';
import 'player_inputs.dart';
import 'player_service.dart';

/// What is offered for browsing from outside the app (SON-24): the watch app
/// and the media session (Android Auto) list these and play from them.
abstract class MediaLibrary {
  /// The playlists in the library's order (Favorites first).
  Future<List<PlaylistSummary>> playlists();

  /// A playlist's songs in order.
  Future<List<PlaylistTrack>> playlistTracks(String playlistId);

  /// The last [n] songs played, newest first.
  Future<List<Track>> recentTracks(int n);
}

/// [MediaLibrary] over the app's repositories.
class RepositoryMediaLibrary implements MediaLibrary {
  RepositoryMediaLibrary(this._library, this._history);

  final LibraryRepository _library;
  final PlayHistoryRepository _history;

  @override
  Future<List<PlaylistSummary>> playlists() => _library.watchPlaylists().first;

  @override
  Future<List<PlaylistTrack>> playlistTracks(String playlistId) =>
      _library.watchPlaylistTracks(playlistId).first;

  @override
  Future<List<Track>> recentTracks(int n) => _history.recentTracks(n).first;
}

/// The media ids the session hands out, so a tap can rebuild its queue:
///
/// - [playlists] and [recent]: the two folders under the root;
/// - `playlist/<id>`: a playlist's songs;
/// - `shuffle/<playlist id>`: plays the playlist shuffled;
/// - `entry/<playlist id>/<entry id>`: plays the playlist from that song;
/// - `recent/<track id>`: plays the recently played list from that song.
abstract final class MediaIds {
  static const String playlists = 'playlists';
  static const String recent = 'recent-songs';

  static String playlist(String id) => 'playlist/$id';
  static String shuffle(String playlistId) => 'shuffle/$playlistId';
  static String entry(String playlistId, String entryId) =>
      'entry/$playlistId/$entryId';
  static String recentSong(String trackId) => 'recent/$trackId';

  /// [id]'s kind and its parts: ('playlist', [id]), ('entry', [pl, entry])…
  /// or null for an id not handed out here.
  static (String, List<String>)? parse(String id) {
    final slash = id.indexOf('/');
    if (slash < 0) return null;
    final kind = id.substring(0, slash);
    final rest = id.substring(slash + 1);
    switch (kind) {
      case 'playlist' || 'shuffle' || 'recent':
        return rest.isEmpty ? null : (kind, [rest]);
      case 'entry':
        final cut = rest.indexOf('/');
        if (cut <= 0 || cut == rest.length - 1) return null;
        return (kind, [rest.substring(0, cut), rest.substring(cut + 1)]);
    }
    return null;
  }
}

/// One thing a [MediaBrowser] lists: a [folder] to open or something to play.
class MediaNode {
  const MediaNode({
    required this.id,
    required this.title,
    this.detail,
    this.track,
    this.folder = false,
  });

  final String id;
  final String title;

  /// "12 songs", for a playlist.
  final String? detail;

  /// The song it plays, if it is one.
  final Track? track;
  final bool folder;
}

/// Lists a [MediaLibrary] by [MediaIds] and plays from it, as tapping in the
/// app would: through [PlayerInputs], so a room's guest asks the host.
class MediaBrowser {
  MediaBrowser(this._library, this._player, this._inputs, {Random? random})
    : _random = random ?? Random();

  final MediaLibrary _library;
  final PlayerService _player;
  final PlayerInputs _inputs;

  /// Where a Shuffle item starts.
  final Random _random;

  /// How many recently played songs are listed.
  static const int recentCount = 50;

  /// The two folders everything is in.
  static const List<MediaNode> root = [
    MediaNode(id: MediaIds.playlists, title: 'Playlists', folder: true),
    MediaNode(id: MediaIds.recent, title: 'Recently played', folder: true),
  ];

  /// What is in the folder [id]; empty for an unknown one. Throws what the
  /// library throws.
  Future<List<MediaNode>> children(String id) async {
    if (id == MediaIds.playlists) {
      return [
        for (final p in await _library.playlists())
          MediaNode(
            id: MediaIds.playlist(p.id),
            title: p.name,
            detail: p.trackCount == 1 ? '1 song' : '${p.trackCount} songs',
            folder: true,
          ),
      ];
    }
    if (id == MediaIds.recent) {
      return [
        for (final t in await _recent()) _song(MediaIds.recentSong(t.id), t),
      ];
    }
    if (MediaIds.parse(id) case ('playlist', [final playlistId])) {
      final rows = await _rows(playlistId);
      if (rows.isEmpty) return const [];
      return [
        MediaNode(id: MediaIds.shuffle(playlistId), title: 'Shuffle'),
        for (final r in rows)
          _song(MediaIds.entry(playlistId, r.entryId), r.track),
      ];
    }
    return const [];
  }

  /// Plays the item [id] and the list it is in. Returns false when there is
  /// nothing to play for it (an unknown id, or a song gone since it was
  /// listed). Throws what the library throws.
  Future<bool> play(String id) async {
    switch (MediaIds.parse(id)) {
      case ('shuffle', [final playlistId]):
        final rows = await _rows(playlistId);
        if (rows.isEmpty) return false;
        if (_inputs.room == null) _player.setShuffle(true);
        await _inputs.playQueue(
          [for (final r in rows) r.track],
          startIndex: _random.nextInt(rows.length),
          sourcePlaylistId: playlistId,
        );
        return true;
      case ('entry', [final playlistId, final entryId]):
        final rows = await _rows(playlistId);
        final index = rows.indexWhere((r) => r.entryId == entryId);
        if (index < 0) return false;
        await _inputs.playQueue(
          [for (final r in rows) r.track],
          startIndex: index,
          sourcePlaylistId: playlistId,
        );
        return true;
      case ('recent', [final trackId]):
        final tracks = await _recent();
        final index = tracks.indexWhere((t) => t.id == trackId);
        if (index < 0) return false;
        await _inputs.playQueue(tracks, startIndex: index);
        return true;
    }
    AppLog.w('media browse: nothing to play for $id');
    return false;
  }

  /// Play: with nothing loaded, the most recently played song, with the
  /// recently played list as the queue.
  Future<void> playOrResume() async {
    if (_player.state.current != null || _inputs.room != null) {
      return _inputs.play();
    }
    final tracks = await _recent();
    if (tracks.isNotEmpty) await _inputs.playQueue(tracks);
  }

  Future<List<Track>> _recent() async => [
    for (final t in await _library.recentTracks(recentCount))
      if (!t.unavailable) t,
  ];

  /// A playlist's rows that can play here: not a missing file, not
  /// unavailable.
  Future<List<PlaylistTrack>> _rows(String playlistId) async => [
    for (final r in await _library.playlistTracks(playlistId))
      if (!r.fileMissing && !r.track.unavailable) r,
  ];

  static MediaNode _song(String id, Track t) =>
      MediaNode(id: id, title: t.title, detail: t.artist, track: t);
}
