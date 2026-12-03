import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/log.dart';
import '../../providers.dart';
import '../shell/window_controls.dart';

/// Whether the desktop window is fullscreen. Only Now Playing offers it, and
/// the shell has no way out of it, so it ends when Now Playing goes (when
/// nothing watches this any more).
final fullScreenProvider = NotifierProvider.autoDispose<FullScreen, bool>(
  FullScreen.new,
);

class FullScreen extends Notifier<bool> {
  /// [state], readable while disposing.
  bool _on = false;

  @override
  bool build() {
    final controls = ref.watch(windowControlsProvider);
    final sub = controls.fullScreenChanges.listen(_set);
    ref.onDispose(() {
      unawaited(sub.cancel());
      if (_on) unawaited(_ask(false, controls));
    });
    return _on = false;
  }

  void _set(bool on) => state = _on = on;

  Future<void> toggle() => _change(!_on);

  Future<void> leave() => _change(false);

  Future<void> _change(bool on) async {
    if (on == _on) return;
    // At once, not when the window reports it: leaving the player right after
    // must know to undo it.
    _set(on);
    final done = await _ask(on, ref.read(windowControlsProvider));
    if (!done && ref.mounted) _set(!on);
  }

  static Future<bool> _ask(bool on, WindowControls controls) async {
    try {
      await controls.setFullScreen(on);
      return true;
    } on Object catch (e, s) {
      AppLog.w('Could not ${on ? 'enter' : 'leave'} fullscreen', e, s);
      return false;
    }
  }
}

/// Now Playing's fullscreen button, with its keys: F11 switches, Esc leaves.
class FullScreenButton extends ConsumerStatefulWidget {
  const FullScreenButton({required this.color, super.key});

  final Color color;

  @override
  ConsumerState<FullScreenButton> createState() => _FullScreenButtonState();
}

class _FullScreenButtonState extends ConsumerState<FullScreenButton> {
  @override
  void initState() {
    super.initState();
    // Not a Shortcuts widget: those need the focus, which is nowhere in
    // particular after a click on the page.
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    // With a menu or a dialog open, the keys are theirs.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final fullScreen = ref.read(fullScreenProvider.notifier);
    if (event.logicalKey == LogicalKeyboardKey.f11) {
      unawaited(fullScreen.toggle());
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        ref.read(fullScreenProvider)) {
      unawaited(fullScreen.leave());
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final on = ref.watch(fullScreenProvider);
    return IconButton(
      key: const Key('nowPlaying.fullScreen'),
      tooltip: on ? 'Exit full screen (Esc)' : 'Full screen (F11)',
      iconSize: 24,
      color: widget.color,
      icon: Icon(on ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
      onPressed: ref.read(fullScreenProvider.notifier).toggle,
    );
  }
}
