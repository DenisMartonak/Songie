import 'dart:async';

import 'package:window_manager/window_manager.dart';

/// The native window's title-bar actions, behind an interface so widget tests
/// never reach the platform plugin.
abstract class WindowControls {
  Future<void> minimize();
  Future<void> maximizeOrRestore();
  Future<void> close();
  Future<bool> isMaximized();

  /// Emits `true` when the window is maximized and `false` when restored.
  Stream<bool> get maximizedChanges;

  /// Covers the whole screen, taskbar included, or goes back to the window.
  Future<void> setFullScreen(bool on);

  /// Emits `true` when the window goes fullscreen and `false` when it leaves
  /// it, whoever asked (the window manager can too).
  Stream<bool> get fullScreenChanges;
}

/// [WindowControls] over `window_manager`.
class WindowManagerControls with WindowListener implements WindowControls {
  WindowManagerControls();

  late final StreamController<bool> _changes = _controller();
  late final StreamController<bool> _fullScreen = _controller();

  /// Listens to the window while either stream has listeners.
  StreamController<bool> _controller() => StreamController<bool>.broadcast(
    onListen: () {
      if (_listening++ == 0) windowManager.addListener(this);
    },
    onCancel: () {
      if (--_listening == 0) windowManager.removeListener(this);
    },
  );
  int _listening = 0;

  @override
  Future<void> minimize() => windowManager.minimize();

  @override
  Future<void> maximizeOrRestore() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  @override
  Future<void> close() => windowManager.close();

  @override
  Future<bool> isMaximized() => windowManager.isMaximized();

  @override
  Stream<bool> get maximizedChanges => _changes.stream;

  @override
  Future<void> setFullScreen(bool on) => windowManager.setFullScreen(on);

  @override
  Stream<bool> get fullScreenChanges => _fullScreen.stream;

  @override
  void onWindowEnterFullScreen() => _fullScreen.add(true);

  @override
  void onWindowLeaveFullScreen() => _fullScreen.add(false);

  @override
  void onWindowMaximize() => _changes.add(true);

  @override
  void onWindowUnmaximize() => _changes.add(false);
}
