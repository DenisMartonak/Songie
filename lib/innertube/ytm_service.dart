import '../core/log.dart';
import '../core/result.dart';
import '../lyrics/lyrics.dart';
import 'clients.dart';
import 'innertube_client.dart';
import 'yt_session.dart';
import 'player_stream_source.dart';
import 'ytm_models.dart';
import 'ytm_parse.dart';

/// YouTube Music search and radio over the WEB_REMIX identity.
class YtmService {
  YtmService(this._c);

  final InnertubeClient _c;

  /// Search filter `params`, as recorded in docs/innertube-notes.md
  /// (playlists = Community playlists).
  static const searchParams = {
    YtmSearchKind.songs: 'EgWKAQIIAWoSEAUQCRADEAQQEBAKEA4QFRAR',
    YtmSearchKind.videos: 'EgWKAQIQAWoSEAUQCRADEAQQEBAKEA4QFRAR',
    YtmSearchKind.albums: 'EgWKAQIYAWoSEAUQCRADEAQQEBAKEA4QFRAR',
    YtmSearchKind.artists: 'EgWKAQIgAWoSEAUQCRADEAQQEBAKEA4QFRAR',
    YtmSearchKind.playlists: 'EgeKAQQoAEABahIQBRAJEAMQBBAQEAoQDhAVEBE%3D',
  };

  /// ytmusicapi-style continuation URL params (the token also stays in the
  /// body). Unverified against the live API until Plan 5 Task 11.
  static Map<String, String> _continuationQuery(String token) => {
    'ctoken': token,
    'continuation': token,
    'type': 'next',
  };

  Future<Result<YtmSearchPage>> search(
    String query,
    YtmSearchKind kind, {
    String? continuation,
  }) async {
    final res = await _c.call(
      kWebRemix,
      'search',
      continuation != null
          ? {'continuation': continuation}
          : {'query': query, 'params': searchParams[kind]},
      query: continuation == null ? null : _continuationQuery(continuation),
    );
    switch (res) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final page = searchRows(value);
        final items = <Object>[];
        var otherKind = 0;
        for (final row in page.rows) {
          final item = parseListItem(row);
          if (item == null) continue;
          if (_matches(kind, item)) {
            items.add(item);
          } else {
            otherKind++;
          }
        }
        if (otherKind > 0) {
          AppLog.i(
            'ytm search ${kind.name}: dropped $otherKind other-kind rows',
          );
        }
        return Ok(YtmSearchPage(items, page.continuation));
    }
  }

  static bool _matches(YtmSearchKind kind, Object item) => switch (kind) {
    YtmSearchKind.songs || YtmSearchKind.videos => item is YtmSong,
    YtmSearchKind.albums => item is YtmAlbum,
    YtmSearchKind.artists => item is YtmArtist,
    YtmSearchKind.playlists => item is YtmPlaylist,
  };

  /// The radio queue for [videoId]: its own radio (`RDAMVM<videoId>`), or
  /// with [playlistId] that radio playlist (an artist's radio) started from
  /// [videoId].
  Future<Result<YtmRadio>> radio(
    String videoId, {
    String? continuation,
    String? playlistId,
  }) async {
    final res = await _c.call(
      kWebRemix,
      'next',
      continuation != null
          ? {'continuation': continuation}
          : {
              'videoId': videoId,
              'playlistId': playlistId ?? 'RDAMVM$videoId',
              'params': 'wAEB',
              'isAudioOnly': true,
              'enablePersistentPlaylistPanel': true,
              'tunerSettingValue': 'AUTOMIX_SETTING_NORMAL',
            },
      query: continuation == null ? null : _continuationQuery(continuation),
    );
    switch (res) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final page = panelRows(value);
        final songs = <YtmSong>[];
        YtmSong? current;
        for (final row in page.rows) {
          final s = parsePanelVideo(row);
          if (s == null) continue;
          if (continuation == null && current == null && s.videoId == videoId) {
            current = s;
          } else {
            songs.add(s);
          }
        }
        return Ok(YtmRadio(songs, page.continuation, current: current));
    }
  }

  /// Plain lyrics for [videoId] (signed out): `next` for the Lyrics tab, then
  /// `browse` for its text. Ok(null) when the song has none.
  Future<Result<TrackLyrics?>> lyrics(String videoId) async {
    final next = await _c.call(kWebRemix, 'next', {
      'videoId': videoId,
      'isAudioOnly': true,
    });
    switch (next) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final id = lyricsBrowseId(value);
        if (id == null) return const Ok(null);
        final page = await _browse(id);
        return switch (page) {
          Err(:final failure) => Err(failure),
          Ok(:final value) => Ok(parseLyricsBrowse(value)),
        };
    }
  }

  /// A first page with no sections at all means YouTube changed the home
  /// shape: an unexpected-shape Err (Home shows Retry), not a silent empty
  /// feed. An empty continuation page is just the end of the feed.
  ///
  /// With a [session] the request (and its continuations) goes out signed in;
  /// the answer's [YtmHome.signedIn] says whether YouTube took it as such.
  Future<Result<YtmHome>> home({
    String? continuation,
    YtSession? session,
  }) async {
    final res = await _browse(
      'FEmusic_home',
      continuation: continuation,
      session: session,
    );
    switch (res) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        if (continuation == null && browseSections(value).sections.isEmpty) {
          AppLog.w('ytm parse: home first page has no sections');
          return _unexpected('home');
        }
        final home = parseHome(value);
        if (session == null) return Ok(home);
        final marker = signedInMarker(value);
        return Ok(
          YtmHome(
            home.shelves,
            home.continuation,
            signedIn: marker != false,
            markerMissing: marker == null,
          ),
        );
    }
  }

  Future<Result<YtmArtistPage>> artist(String browseId) async {
    final res = await _browse(browseId);
    switch (res) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final page = parseArtistPage(value, browseId);
        return page == null ? _unexpected('artist') : Ok(page);
    }
  }

  Future<Result<YtmAlbumPage>> album(String browseId) async {
    final res = await _browse(browseId);
    switch (res) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final page = parseAlbumPage(value, browseId);
        return page == null ? _unexpected('album') : Ok(page);
    }
  }

  /// [browseId] may be given with or without the `VL` prefix. A continuation
  /// page carries a stub [YtmPlaylistPage.playlist] (empty title): keep the
  /// first page's.
  ///
  /// With a [session] the request goes out signed in: the account's own
  /// playlists, Liked Music and its personal mixes (the ones a signed-in Home
  /// shows) load only that way (SON-58).
  Future<Result<YtmPlaylistPage>> playlist(
    String browseId, {
    String? continuation,
    YtSession? session,
  }) async {
    final id = browseId.startsWith('VL') ? browseId : 'VL$browseId';
    final res = await _browse(id, continuation: continuation, session: session);
    final signedIn = session != null;
    switch (res) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final page = playlistRows(value);
        final tracks = parsePlaylistTracks(page.rows);
        if (continuation != null) {
          return Ok(
            YtmPlaylistPage(
              YtmPlaylist(browseId: id, title: ''),
              tracks,
              page.continuation,
              signedIn: signedIn,
            ),
          );
        }
        final header = parsePlaylistHeader(value, id);
        return header == null
            ? _unexpected('playlist')
            : Ok(
                YtmPlaylistPage(
                  header,
                  tracks,
                  page.continuation,
                  signedIn: signedIn,
                ),
              );
    }
  }

  /// The `playbackTracking` URLs of a signed-in WEB_REMIX `player` call, so
  /// a play counts in the account's history. Called only after a play
  /// qualified; its streams are never used. Null on any failure.
  Future<PlaybackTracking?> accountTracking(String videoId, YtSession s) async {
    final res = await _c.call(kWebRemix, 'player', {
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
    }, session: s);
    if (res is! Ok<Json>) return null;
    final t = res.value['playbackTracking'];
    if (t is! Map) return null;
    Uri? base(String key) {
      final v = t[key];
      final u = v is Map ? v['baseUrl'] : null;
      return u is String ? Uri.tryParse(u) : null;
    }

    final playback = base('videostatsPlaybackUrl');
    final watchtime = base('videostatsWatchtimeUrl');
    if (playback == null || watchtime == null) return null;
    return PlaybackTracking(playbackUrl: playback, watchtimeUrl: watchtime);
  }

  Future<Result<Json>> _browse(
    String browseId, {
    String? continuation,
    YtSession? session,
  }) => _c.call(
    kWebRemix,
    'browse',
    continuation != null
        ? {'continuation': continuation}
        : {'browseId': browseId},
    query: continuation == null ? null : _continuationQuery(continuation),
    session: session,
  );

  static Result<T> _unexpected<T>(String what) =>
      Err(Failure(FailureKind.unknown, 'ytm $what: unexpected response shape'));
}

/// What a response says about being signed in (docs/innertube-notes.md,
/// Signed-in marker): the GFEEDBACK `logged_in` param (`"1"` true, `"0"`
/// false), else `mainAppWebResponseContext.loggedOut` (`false` true, `true`
/// false); null when neither is there.
bool? signedInMarker(Map<String, Object?> json) {
  final ctx = json['responseContext'];
  if (ctx is! Map) return null;
  final services = ctx['serviceTrackingParams'];
  if (services is List) {
    for (final s in services) {
      if (s is! Map || s['service'] != 'GFEEDBACK') continue;
      final params = s['params'];
      if (params is! List) continue;
      for (final p in params) {
        if (p is! Map || p['key'] != 'logged_in') continue;
        if (p['value'] == '1') return true;
        if (p['value'] == '0') return false;
      }
    }
  }
  final web = ctx['mainAppWebResponseContext'];
  final loggedOut = web is Map ? web['loggedOut'] : null;
  return loggedOut is bool ? !loggedOut : null;
}
