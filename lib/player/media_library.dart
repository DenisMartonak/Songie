import '../data/database.dart';
import '../library/library_repository.dart';
import '../library/play_history_repository.dart';

/// What the media session offers for browsing (SON-24): a watch's media
/// controller (and later Android Auto) lists these and plays from them.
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
