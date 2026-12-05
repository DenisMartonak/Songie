import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../shell/adaptive_shell.dart' show phoneBreakpoint;
import 'mini_player_mode.dart';
import 'mini_player_view.dart';
import 'mini_window.dart';

/// Counts the dialogs, sheets and menus open on the navigator it observes.
class PopupTracker extends NavigatorObserver {
  int _open = 0;

  bool get anyOpen => _open > 0;

  /// Called as one opens.
  VoidCallback? onOpened;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PopupRoute) return;
    _open++;
    onOpened?.call();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _gone(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _gone(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _gone(oldRoute);
    if (newRoute != null) didPush(newRoute, oldRoute);
  }

  void _gone(Route<dynamic> route) {
    if (route is PopupRoute) _open--;
  }
}

/// Shows the mini player instead of the app ([child]) while the window is
/// small. The app stays as it was, laid out at its last size, so it comes back
/// with its pages, scroll positions and panes. Ctrl+M switches; a dialog or a
/// page opened meanwhile (an update, a shared link) brings the app back.
class MiniPlayerHost extends ConsumerStatefulWidget {
  const MiniPlayerHost({
    required this.child,
    this.popups,
    this.navigation,
    super.key,
  });

  final Widget child;
  final PopupTracker? popups;

  /// Notifies when the app goes to another page.
  final Listenable? navigation;

  @override
  ConsumerState<MiniPlayerHost> createState() => _MiniPlayerHostState();
}

class _MiniPlayerHostState extends ConsumerState<MiniPlayerHost> {
  /// The app's size while it last had the window.
  Size _appSize = kMinWindowSize;

  /// What had the focus when the mini player took over.
  FocusNode? _focusBefore;
  bool _wasMini = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    widget.popups?.onOpened = _bringBack;
    widget.navigation?.addListener(_bringBack);
  }

  @override
  void didUpdateWidget(MiniPlayerHost old) {
    super.didUpdateWidget(old);
    if (old.popups != widget.popups) {
      old.popups?.onOpened = null;
      widget.popups?.onOpened = _bringBack;
    }
    if (old.navigation != widget.navigation) {
      old.navigation?.removeListener(_bringBack);
      widget.navigation?.addListener(_bringBack);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    widget.popups?.onOpened = null;
    widget.navigation?.removeListener(_bringBack);
    super.dispose();
  }

  void _bringBack() {
    // Routes can change while widgets build, when no provider may.
    scheduleMicrotask(() {
      if (mounted) unawaited(ref.read(miniPlayerOpenProvider.notifier).close());
    });
  }

  /// Not a Shortcuts widget: those need the focus, which the player page
  /// doesn't hold after a click.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyM ||
        !HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isShiftPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        !ref.read(hasCustomTitleBarProvider)) {
      return false;
    }
    // A dialog waits for its answer in the big window.
    if (widget.popups?.anyOpen ?? false) return false;
    unawaited(ref.read(miniPlayerOpenProvider.notifier).toggle());
    return true;
  }

  void _onSwitched(bool mini) {
    _wasMini = mini;
    if (mini) {
      _focusBefore = FocusManager.instance.primaryFocus;
      return;
    }
    final focus = _focusBefore;
    _focusBefore = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (focus?.context?.mounted ?? false)) focus!.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final open = ref.watch(miniPlayerOpenProvider);
    // The window takes its time both ways; what fits it decides.
    final mini = open && media.size.width < phoneBreakpoint;
    if (!mini) _appSize = media.size;
    if (mini != _wasMini) _onSwitched(mini);
    // The same widgets around the app either way, or it would start over.
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: mini,
          child: TickerMode(
            enabled: !mini,
            child: ExcludeFocus(
              excluding: mini,
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: _appSize.width,
                maxWidth: _appSize.width,
                minHeight: _appSize.height,
                maxHeight: _appSize.height,
                child: MediaQuery(
                  data: media.copyWith(size: _appSize),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
        if (mini)
          MiniPlayerView(
            style:
                ref.watch(miniPlayerStyleProvider).value ??
                MiniPlayerStyle.cover,
          ),
      ],
    );
  }
}
