import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import '../motion/motion.dart';
import '../widgets/app_menu.dart';

/// Whether songs can be selected here (SON-62): with a mouse and a keyboard.
bool get canSelectSongs => switch (defaultTargetPlatform) {
  TargetPlatform.linux ||
  TargetPlatform.windows ||
  TargetPlatform.macOS => true,
  _ => false,
};

bool get _ctrl =>
    HardwareKeyboard.instance.isControlPressed ||
    HardwareKeyboard.instance.isMetaPressed;

/// Whether a click now selects rather than plays.
bool get selectingClick =>
    canSelectSongs && (_ctrl || HardwareKeyboard.instance.isShiftPressed);

/// Which rows of a list are selected, by entry id (the same song can be in a
/// playlist twice). Ids whose row is gone or filtered out stay here but count
/// for nothing: ask with the rows shown.
class SongSelection {
  final Set<String> _ids = {};

  /// Where a Shift+click's range starts: the row clicked last.
  String? _anchor;

  bool contains(String id) => _ids.contains(id);

  /// A Ctrl and/or Shift click on [id], one of the [shown] rows.
  void click(String id, List<String> shown) {
    final from = _anchor == null ? -1 : shown.indexOf(_anchor!);
    if (HardwareKeyboard.instance.isShiftPressed && from >= 0) {
      final to = shown.indexOf(id);
      // Ctrl+Shift adds the range to what is selected. The anchor stays, so
      // another Shift+click changes the range's end.
      if (!_ctrl) _ids.clear();
      _ids.addAll(
        from <= to ? shown.sublist(from, to + 1) : shown.sublist(to, from + 1),
      );
      return;
    }
    if (!_ids.remove(id)) _ids.add(id);
    _anchor = id;
  }

  void selectAll(List<String> shown) {
    _ids.addAll(shown);
    _anchor ??= shown.firstOrNull;
  }

  void clear() {
    _ids.clear();
    _anchor = null;
  }
}

/// What the selection bar and a selected row's right-click menu offer; null
/// for what doesn't apply to the songs selected.
typedef SelectionActions = ({
  VoidCallback? onQueue,
  VoidCallback onPlaylist,
  VoidCallback? onDownload,
  VoidCallback? onRemove,
});

/// "1 selected", with what can be done to them, floating over the list.
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    required this.count,
    required this.actions,
    required this.onClear,
    super.key,
  });

  /// The room the list leaves under its last row for the bar.
  static const double space = 72;

  /// Narrower than this the actions are icons only.
  static const double _labelsFrom = 740;

  final int count;
  final SelectionActions actions;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final error = Theme.of(context).colorScheme.error;
    return LayoutBuilder(
      builder: (context, box) {
        final labels = box.maxWidth >= _labelsFrom;
        Widget action(
          String key,
          IconData icon,
          String label,
          VoidCallback? onPressed, {
          Color? color,
        }) {
          if (onPressed == null) return const SizedBox.shrink();
          return labels
              ? TextButton.icon(
                  key: Key('selection.$key'),
                  style: TextButton.styleFrom(
                    foregroundColor: color ?? colors.text,
                  ),
                  icon: Icon(icon, size: 20),
                  label: Text(label),
                  onPressed: onPressed,
                )
              : IconButton(
                  key: Key('selection.$key'),
                  tooltip: label,
                  color: color ?? colors.text,
                  iconSize: 20,
                  icon: Icon(icon),
                  onPressed: onPressed,
                );
        }

        return Material(
          key: const Key('selection.bar'),
          elevation: 8,
          color: Color.alphaBlend(
            colors.accent.withValues(alpha: 0.16),
            colors.surface,
          ),
          borderRadius: BorderRadius.circular(colors.radius + 6),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    '$count selected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                action(
                  'queue',
                  Icons.queue_music,
                  'Add to queue',
                  actions.onQueue,
                ),
                action(
                  'playlist',
                  Icons.playlist_add,
                  'Add to playlist',
                  actions.onPlaylist,
                ),
                action(
                  'download',
                  Icons.download_outlined,
                  'Download',
                  actions.onDownload,
                ),
                action(
                  'remove',
                  Icons.remove_circle_outline,
                  'Remove',
                  actions.onRemove,
                  color: error,
                ),
                IconButton(
                  key: const Key('selection.clear'),
                  tooltip: 'Clear selection (Esc)',
                  color: colors.mutedText,
                  iconSize: 20,
                  icon: const Icon(Icons.close),
                  onPressed: onClear,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// [SelectionBar] fading in at the bottom of [child] while [bar] is there.
class SelectionBarHost extends StatelessWidget {
  const SelectionBarHost({required this.bar, required this.child, super.key});

  final Widget? bar;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: child),
      Positioned(
        left: 16,
        right: 16,
        bottom: 12,
        child: Center(
          heightFactor: 1,
          child: AnimatedSwitcher(
            duration: Motion.of(context).quick,
            child: bar ?? const SizedBox.shrink(),
          ),
        ),
      ),
    ],
  );
}

/// The menu a right-click on one of [count] selected songs opens at [at].
Future<void> showSelectionMenu(
  BuildContext context, {
  required Offset at,
  required int count,
  required SelectionActions actions,
}) async {
  final chosen = await showMenuPanel<VoidCallback>(
    context,
    anchor: at & Size.zero,
    cardKey: const Key('selection.menu'),
    child: MenuPanel(
      title: '$count selected',
      rows: [
        if (actions.onQueue case final onQueue?)
          MenuEntry(
            key: const Key('selectionMenu.queue'),
            icon: Icons.queue_music,
            label: 'Add to queue',
            onChosen: onQueue,
          ),
        MenuEntry(
          key: const Key('selectionMenu.playlist'),
          icon: Icons.playlist_add,
          label: 'Add to playlist',
          onChosen: actions.onPlaylist,
        ),
        if (actions.onDownload case final onDownload?)
          MenuEntry(
            key: const Key('selectionMenu.download'),
            icon: Icons.download_outlined,
            label: 'Download',
            onChosen: onDownload,
          ),
      ],
      danger: switch (actions.onRemove) {
        final onRemove? => MenuEntry(
          key: const Key('selectionMenu.remove'),
          icon: Icons.remove_circle_outline,
          label: 'Remove from this playlist',
          onChosen: onRemove,
        ),
        null => null,
      },
    ),
  );
  if (context.mounted) chosen?.call();
}
