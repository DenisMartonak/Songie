import 'dart:async';

import '../../core/log.dart';
import '../../player/player_service.dart';

/// The window's name when nothing plays; also what the native runners
/// open the window with.
const String kAppWindowTitle = 'Songies';

/// The window's name for [s]: `Songies - <title> by <artist>` while a song
/// plays, only "Songies" when nothing does (no song, stopped or paused).
String windowTitle(PlayerState? s) {
  final track = s?.current;
  if (s == null || track == null || !s.playing) return kAppWindowTitle;
  final title = track.title.trim();
  final artist = track.artist.trim();
  final song = artist.isEmpty ? title : '$title by $artist';
  return '$kAppWindowTitle - $song';
}

/// Keeps the desktop window's name (taskbar, Alt+Tab, screen sharing) on the
/// playing song (SON-65). Works only from player changes, and calls
/// [_setTitle] only when the name changes, not on every position tick.
class WindowTitle {
  WindowTitle(Stream<PlayerState> states, this._setTitle) {
    _sub = states.listen((s) {
      final title = windowTitle(s);
      if (title == _last) return;
      _last = title;
      _setTitle(title).catchError((Object e) {
        AppLog.w('Could not set the window title: $e');
      });
    });
  }

  final Future<void> Function(String title) _setTitle;
  late final StreamSubscription<PlayerState> _sub;

  /// The window opens as "Songies", so nothing needs setting until a song
  /// plays.
  String _last = kAppWindowTitle;

  Future<void> dispose() => _sub.cancel();
}
