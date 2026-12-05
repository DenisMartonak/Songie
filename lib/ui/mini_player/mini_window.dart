import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/log.dart';

/// The smallest the normal desktop window gets.
const Size kMinWindowSize = Size(900, 600);

/// How the desktop mini player looks.
enum MiniPlayerStyle {
  /// The cover fills the window, with the song's name on it.
  cover('Cover', Size(240, 240)),

  /// A small cover with the name beside it.
  bar('Slim bar', Size(360, 64));

  const MiniPlayerStyle(this.label, this.size);

  final String label;
  final Size size;

  /// The style stored as [name]; [cover] for none or an unknown one.
  static MiniPlayerStyle parse(String? name) =>
      values.asNameMap()[name] ?? cover;
}

/// Where a mini player of [size] goes: at [last] if it is still wholly on one
/// of the [screens], else at the bottom right of the [primary] one.
Offset miniWindowPosition({
  required Size size,
  required Offset? last,
  required List<Rect> screens,
  required Rect primary,
}) {
  const margin = 16.0;
  if (last != null) {
    final rect = last & size;
    final onScreen = screens.any(
      (s) =>
          rect.left >= s.left &&
          rect.top >= s.top &&
          rect.right <= s.right &&
          rect.bottom <= s.bottom,
    );
    if (onScreen) return last;
  }
  return Offset(
    primary.right - size.width - margin,
    primary.bottom - size.height - margin,
  );
}

/// Turns the app's window into the mini player's and back, behind an
/// interface so widget tests never reach the platform plugins.
abstract class MiniWindow {
  /// Shrinks the window to [size]; throws if it doesn't get small.
  Future<void> enter(Size size);

  /// Gives the window back as it was before [enter].
  Future<void> leave();

  /// Moves the window with the mouse until its button is released.
  Future<void> startDragging();
}

/// [MiniWindow] over `window_manager`.
class WindowManagerMiniWindow with WindowListener implements MiniWindow {
  WindowManagerMiniWindow({
    required this.loadPosition,
    required this.savePosition,
  });

  final Future<String?> Function() loadPosition;
  final Future<void> Function(String position) savePosition;

  /// The window before [enter]; null while it is the normal one.
  ({Rect bounds, bool maximized})? _before;

  @override
  Future<void> enter(Size size) async {
    if (await windowManager.isFullScreen()) {
      await windowManager.setFullScreen(false);
      await _settle();
    }
    final maximized = await windowManager.isMaximized();
    if (maximized) {
      await windowManager.unmaximize();
      await _settle();
    }
    final bounds = await windowManager.getBounds();
    _before = (bounds: bounds, maximized: maximized);

    // Windows counts the invisible resize borders as part of the window.
    final content = _contentSize;
    final outer = Platform.isWindows
        ? Size(
            size.width + (bounds.width - content.width).clamp(0, 40),
            size.height + (bounds.height - content.height).clamp(0, 40),
          )
        : size;
    if (Platform.isWindows) {
      await windowManager.setMinimumSize(outer);
      await windowManager.setBounds(await _position(outer) & outer);
      await windowManager.setAlwaysOnTop(true);
      windowManager.addListener(this);
      await windowManager.setMaximumSize(outer);
    } else {
      await _setGtkSizeLimits(min: outer, max: outer);
      await windowManager.setSize(outer);
    }
    if (!await _until((s) => s.width < kMinWindowSize.width * 0.8)) {
      throw StateError('the window stayed at $_contentSize');
    }
  }

  @override
  Future<void> leave() async {
    final before = _before;
    if (before == null) return;
    _before = null;
    windowManager.removeListener(this);
    if (Platform.isWindows) {
      // Windows ignores negative sizes.
      await windowManager.setMaximumSize(const Size(100000, 100000));
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setBounds(before.bounds);
      await windowManager.setMinimumSize(kMinWindowSize);
    } else {
      await _setGtkSizeLimits(min: kMinWindowSize);
      await windowManager.setSize(before.bounds.size);
    }
    if (before.maximized) await windowManager.maximize();
    await _until((s) => s.width >= kMinWindowSize.width * 0.8);
  }

  @override
  Future<void> startDragging() => windowManager.startDragging();

  @override
  void onWindowMoved() => unawaited(_savePosition());

  Future<void> _savePosition() async {
    try {
      final at = await windowManager.getPosition();
      if (_before != null) await savePosition('${at.dx},${at.dy}');
    } on Object catch (e, s) {
      AppLog.w('Could not save where the mini player is', e, s);
    }
  }

  Future<Offset> _position(Size size) async {
    Rect area(Display d) =>
        (d.visiblePosition ?? Offset.zero) & (d.visibleSize ?? d.size);
    final screens = await screenRetriever.getAllDisplays();
    return miniWindowPosition(
      size: size,
      last: parseMiniWindowPosition(await loadPosition()),
      screens: [for (final d in screens) area(d)],
      primary: area(await screenRetriever.getPrimaryDisplay()),
    );
  }

  static const _gtkWindow = MethodChannel('songies/window');

  /// Limits the content's size, through linux/runner/my_application.cc.
  /// window_manager's limits (and GTK's own) count the window's invisible
  /// shadow border, so on Wayland the content came out smaller by it: 45 px a
  /// side, so a 360 x 64 limit gave 270 x 1. The runner adds the border.
  static Future<void> _setGtkSizeLimits({required Size min, Size? max}) =>
      _gtkWindow.invokeMethod<void>('setSizeLimits', {
        'minWidth': min.width,
        'minHeight': min.height,
        'maxWidth': max?.width ?? -1.0,
        'maxHeight': max?.height ?? -1.0,
      });

  static Size get _contentSize {
    final view = PlatformDispatcher.instance.views.first;
    return view.physicalSize / view.devicePixelRatio;
  }

  static const _step = Duration(milliseconds: 20);

  /// Waits, a second at most, for the window to reach [done]: the system
  /// resizes it in its own time.
  static Future<bool> _until(bool Function(Size) done) async {
    for (var i = 0; i < 50; i++) {
      if (done(_contentSize)) return true;
      await Future<void>.delayed(_step);
    }
    return done(_contentSize);
  }

  /// Waits for a size change to arrive and stop, a second at most.
  static Future<void> _settle() async {
    var last = _contentSize;
    var same = 0;
    for (var i = 0; i < 50 && same < 8; i++) {
      await Future<void>.delayed(_step);
      final now = _contentSize;
      same = now == last ? same + 1 : 0;
      last = now;
    }
  }
}

/// The position stored as `x,y`; null for none or an unreadable one.
Offset? parseMiniWindowPosition(String? text) {
  final parts = text?.split(',');
  if (parts == null || parts.length != 2) return null;
  final x = double.tryParse(parts[0]), y = double.tryParse(parts[1]);
  if (x == null || y == null || !x.isFinite || !y.isFinite) return null;
  return Offset(x, y);
}
