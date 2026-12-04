import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/log.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import 'window_controls.dart';

/// The desktop window's custom title bar: the app name and the window
/// buttons. Dragging anywhere else moves the window.
class TitleBar extends ConsumerWidget {
  const TitleBar({super.key});

  static const double height = 46;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return SizedBox(
      key: const Key('titleBar'),
      height: height,
      // The drag area sits behind the controls instead of around them: its
      // double-tap recognizer would otherwise hold back clicks on them.
      child: Stack(
        children: [
          const Positioned.fill(
            child: DragToMoveArea(child: SizedBox.expand()),
          ),
          Row(
            children: [
              // The name lets drags through to the area behind it.
              IgnorePointer(
                child: Row(
                  children: [
                    const SizedBox(width: 14),
                    Icon(Icons.circle, size: 10, color: colors.accent),
                    const SizedBox(width: 8),
                    Text(
                      'Songies',
                      style: TextStyle(
                        color: colors.text,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              ExcludeFocus(
                child: WindowButtons(
                  controls: ref.watch(windowControlsProvider),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Minimize, maximize/restore and close, for a custom title bar.
class WindowButtons extends StatefulWidget {
  const WindowButtons({required this.controls, super.key});

  final WindowControls controls;

  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> {
  bool _maximized = false;
  StreamSubscription<bool>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.controls.maximizedChanges.listen((m) {
      if (mounted) setState(() => _maximized = m);
    });
    widget.controls
        .isMaximized()
        .then((m) {
          if (mounted) setState(() => _maximized = m);
        })
        .catchError((Object e, StackTrace st) {
          AppLog.w('Could not read the window state', e, st);
        });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return Row(
      children: [
        _WindowButton(
          key: const Key('window.minimize'),
          icon: Icons.remove,
          tooltip: 'Minimize',
          color: colors.text,
          onPressed: widget.controls.minimize,
        ),
        _WindowButton(
          key: const Key('window.maximize'),
          icon: _maximized ? Icons.filter_none : Icons.crop_square,
          iconSize: _maximized ? 13 : 15,
          tooltip: _maximized ? 'Restore' : 'Maximize',
          color: colors.text,
          onPressed: widget.controls.maximizeOrRestore,
        ),
        _WindowButton(
          key: const Key('window.close'),
          icon: Icons.close,
          tooltip: 'Close',
          color: colors.text,
          hoverColor: const Color(0xFFE81123),
          onPressed: widget.controls.close,
        ),
      ],
    );
  }
}

class _WindowButton extends StatelessWidget {
  const _WindowButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
    this.iconSize = 16,
    this.hoverColor,
    super.key,
  });

  final IconData icon;
  final double iconSize;
  final String tooltip;
  final Color color;
  final Color? hoverColor;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        hoverColor:
            hoverColor ??
            (Theme.of(context).extension<SongiesColors>()?.text ?? Colors.white)
                .withAlpha(26),
        child: SizedBox(
          width: 46,
          height: TitleBar.height,
          child: Icon(icon, size: iconSize, color: color),
        ),
      ),
    );
  }
}
