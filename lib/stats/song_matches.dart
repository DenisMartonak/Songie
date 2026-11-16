import 'dart:async';
import 'dart:convert';

import '../core/text_normalize.dart';
import '../data/settings_repository.dart';
import '../innertube/ytm_models.dart';

/// A song found on YouTube Music: its video and cover.
typedef SongMatch = ({String videoId, String? coverUrl});

/// [s] lowercased, without accents, spaces or punctuation, for loose
/// comparing ("DJ.ILHAM" and "dj ilham" are the same).
String looseKey(String s) =>
    normalizeForSearch(s)
        .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// Finds top songs without a cover or a video (local files, a friend's
/// local files) on YouTube Music by title and artist, for their cover and
/// to play them. Matches are kept on the device; a song with no match is
/// not asked again until the app restarts, a failed search on the next ask.
class SongMatches {
  SongMatches({required this.settings, required this.search});

  /// Matches kept on the device; the oldest go first.
  static const int most = 500;

  final SettingsRepository settings;

  /// Song results for a search query, best first.
  final Future<List<YtmSong>> Function(String query) search;

  final _matches = <String, SongMatch>{};
  final _none = <String>{};
  final _asking = <String, Future<SongMatch?>>{};

  /// The last search queued; searches run one at a time.
  Future<void> _turn = Future.value();
  final _changes = StreamController<void>.broadcast();
  Future<void>? _loaded;

  Stream<void> get changes => _changes.stream;

  static String _key(String title, String artist) =>
      '${looseKey(title)}\u0000${looseKey(artist)}';

  SongMatch? of(String title, String artist) => _matches[_key(title, artist)];

  /// Reads the kept matches, once. A failed read is tried again next call.
  Future<void> load() => _loaded ??= _load().catchError((Object _) {
    _loaded = null;
  });

  Future<void> _load() async {
    final raw = await settings.getString(kSongMatches);
    if (raw == null) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in map.entries) {
        final v = e.value as Map<String, dynamic>;
        final id = v['v'];
        if (id is! String) continue;
        _matches.putIfAbsent(
          e.key,
          () => (videoId: id, coverUrl: v['c'] as String?),
        );
      }
    } catch (_) {
      // A damaged cache is just a cold one.
    }
    // Rows that asked before the read now find theirs.
    if (_matches.isNotEmpty && !_changes.isClosed) _changes.add(null);
  }

  /// Looks the song up in the background, announcing a match on [changes].
  Future<void> want(String title, String artist) async {
    await find(title, artist);
  }

  /// The match for [title] by [artist] (empty when unknown): kept, else
  /// searched. Null when none is found or the search fails.
  Future<SongMatch?> find(String title, String artist) async {
    await load();
    final key = _key(title, artist);
    final known = _matches[key];
    if (known != null) return known;
    if (_none.contains(key) || looseKey(title).isEmpty) return null;
    return _asking[key] ??= _ask(key, title, artist).whenComplete(() {
      _asking.remove(key);
    });
  }

  Future<SongMatch?> _ask(String key, String title, String artist) async {
    final query = artist.isEmpty ? title : '$title $artist';
    final result = _turn.then((_) => search(query));
    _turn = result.then((_) {}, onError: (Object _) {});
    final List<YtmSong> songs;
    try {
      songs = await result;
    } catch (_) {
      return null; // Asked again next time.
    }
    final pick = _pick(songs, title, artist);
    if (pick == null) {
      _none.add(key);
      return null;
    }
    final match = (videoId: pick.videoId, coverUrl: pick.thumbnailUrl);
    _matches.remove(key);
    _matches[key] = match;
    while (_matches.length > most) {
      _matches.remove(_matches.keys.first);
    }
    try {
      await settings.setString(
        kSongMatches,
        jsonEncode({
          for (final e in _matches.entries)
            e.key: {'v': e.value.videoId, 'c': ?e.value.coverUrl},
        }),
      );
    } catch (_) {}
    if (!_changes.isClosed) _changes.add(null);
    return match;
  }

  /// The first of the top five whose title contains [title] (or the
  /// other way round) and, when [artist] is known, by that artist.
  static YtmSong? _pick(List<YtmSong> songs, String title, String artist) {
    final t = looseKey(title);
    final a = looseKey(artist);
    bool near(String x, String y) =>
        x.isNotEmpty && y.isNotEmpty && (x.contains(y) || y.contains(x));
    for (final s in songs.take(5)) {
      if (!near(looseKey(s.title), t)) continue;
      if (a.isEmpty) return s;
      if (s.artists.any((r) => near(looseKey(r.name), a)) ||
          near(looseKey(s.artistLine), a)) {
        return s;
      }
    }
    return null;
  }

  /// Closes [changes].
  Future<void> dispose() => _changes.close();
}
