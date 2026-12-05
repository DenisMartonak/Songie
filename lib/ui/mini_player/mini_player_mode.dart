import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/log.dart';
import '../../data/settings_repository.dart';
import '../../providers.dart';
import 'mini_window.dart';

final miniWindowProvider = Provider<MiniWindow>((ref) {
  final settings = ref.watch(settingsRepositoryProvider);
  return WindowManagerMiniWindow(
    loadPosition: () => settings.getString(kMiniPlayerPosition),
    savePosition: (p) => settings.setString(kMiniPlayerPosition, p),
  );
});

/// The look picked in Settings → Appearance.
final miniPlayerStyleProvider = StreamProvider<MiniPlayerStyle>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watchString(kMiniPlayerStyle)
      .map(MiniPlayerStyle.parse),
);

/// Whether the desktop window is (or is turning into) the mini player.
final miniPlayerOpenProvider = NotifierProvider<MiniPlayerMode, bool>(
  MiniPlayerMode.new,
);

class MiniPlayerMode extends Notifier<bool> {
  /// The window's last change: each waits for the one before.
  Future<void> _last = Future.value();

  /// What was asked for last; [state] follows once the window has.
  bool _wanted = false;

  @override
  bool build() => false;

  /// Needs a song to show.
  Future<void> open() {
    if (_wanted ||
        !ref.read(hasCustomTitleBarProvider) ||
        ref.read(playerViewProvider).state.current == null) {
      return _last;
    }
    _wanted = true;
    return _last = _last.then((_) => _enter());
  }

  Future<void> close() {
    if (!_wanted) return _last;
    _wanted = false;
    return _last = _last.then((_) => _leave());
  }

  Future<void> toggle() => _wanted ? close() : open();

  Future<void> _enter() async {
    final window = ref.read(miniWindowProvider);
    state = true;
    try {
      final style = await ref
          .read(settingsRepositoryProvider)
          .getString(kMiniPlayerStyle);
      await window.enter(MiniPlayerStyle.parse(style).size);
    } on Object catch (e, s) {
      AppLog.w('Could not open the mini player', e, s);
      _wanted = false;
      await _leave();
    }
  }

  Future<void> _leave() async {
    try {
      await ref.read(miniWindowProvider).leave();
    } on Object catch (e, s) {
      AppLog.w('Could not close the mini player', e, s);
    }
    if (ref.mounted) state = false;
  }
}
