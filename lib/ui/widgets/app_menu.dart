import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../motion/motion.dart';

/// Where a menu opened by the button at [context] goes: at the button on
/// desktop, null (a bottom sheet) on phones.
Rect? menuAnchorOf(BuildContext context) {
  final desktop = switch (defaultTargetPlatform) {
    TargetPlatform.linux ||
    TargetPlatform.windows ||
    TargetPlatform.macOS => true,
    _ => false,
  };
  if (!desktop) return null;
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Shows a menu's [child]: with [anchor] (global coordinates) as a card
/// there, kept on screen; without, as a bottom sheet, [tall] enough for all
/// of it when the screen is. Completes with what the route is popped with.
Future<T?> showMenuPanel<T>(
  BuildContext context, {
  required Rect? anchor,
  required Widget child,
  Key sheetKey = const Key('menu.sheet'),
  Key cardKey = const Key('menu.card'),
  bool tall = false,
}) {
  // Reduced motion opens and closes the menu at once.
  final motion = Motion.of(context);
  final style = AnimationStyle(
    curve: Motion.standardCurve,
    duration: motion.standard,
    reverseDuration: motion.quick,
  );
  if (anchor == null) {
    return showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: tall,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      sheetAnimationStyle: style,
      builder: (_) => SingleChildScrollView(
        key: sheetKey,
        padding: const EdgeInsets.only(bottom: 8),
        child: child,
      ),
    );
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  return navigator.push(
    _CardRoute<T>(
      anchor: Rect.fromPoints(
        overlay.globalToLocal(anchor.topLeft),
        overlay.globalToLocal(anchor.bottomRight),
      ),
      style: style,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      cardKey: cardKey,
      child: child,
    ),
  );
}

/// A button that opens a menu of [MenuEntry]s, built by [panel] when it
/// opens. The chosen entry's action runs once the menu has closed.
class MenuButton extends StatelessWidget {
  const MenuButton({
    required this.tooltip,
    required this.icon,
    required this.panel,
    super.key,
  });

  final String tooltip;
  final Widget icon;
  final WidgetBuilder panel;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    icon: icon,
    onPressed: () async {
      final chosen = await showMenuPanel<VoidCallback>(
        context,
        anchor: menuAnchorOf(context),
        tall: true,
        child: Builder(builder: panel),
      );
      if (context.mounted) chosen?.call();
    },
  );
}

/// One thing a [MenuButton]'s menu offers.
@immutable
class MenuEntry {
  const MenuEntry({
    this.key,
    required this.icon,
    required this.label,
    this.detail,
    this.selected,
    this.enabled = true,
    required this.onChosen,
  });

  final Key? key;
  final IconData icon;
  final String label;

  /// A second, muted line (rows only).
  final String? detail;

  /// For a choice: whether it is the one in use.
  final bool? selected;

  /// False greys the row out and ignores taps (rows only); its [detail]
  /// says why.
  final bool enabled;
  final VoidCallback onChosen;
}

/// A [MenuButton]'s menu: a title or [header], [tiles] side by side, [rows],
/// then [danger] in the error colour under a divider.
class MenuPanel extends StatelessWidget {
  const MenuPanel({
    this.title,
    this.header,
    this.tiles = const [],
    this.rows = const [],
    this.danger,
    this.tilesLast = false,
    super.key,
  });

  final String? title;
  final Widget? header;
  final List<MenuEntry> tiles;
  final List<MenuEntry> rows;
  final MenuEntry? danger;

  /// The tiles go under the rows (the sort's direction).
  final bool tilesLast;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    void choose(MenuEntry e) =>
        Navigator.of(context).pop<VoidCallback>(e.onChosen);
    Widget row(MenuEntry e, {Color? color}) => Semantics(
      selected: e.selected,
      child: ListTile(
        key: e.key,
        enabled: e.enabled,
        leading: Icon(
          e.icon,
          color: !e.enabled
              ? colors.mutedText
              : color ?? (e.selected == true ? colors.accent : colors.text),
        ),
        title: Text(
          e.label,
          style: TextStyle(
            color: e.enabled ? color ?? colors.text : colors.mutedText,
            fontWeight: e.selected == true ? FontWeight.w700 : null,
          ),
        ),
        subtitle: e.detail == null
            ? null
            : Text(
                e.detail!,
                style: TextStyle(color: colors.mutedText, fontSize: 13),
              ),
        trailing: e.selected == true
            ? Icon(Icons.check_rounded, color: colors.accent)
            : null,
        onTap: () => choose(e),
      ),
    );
    final tileRow = Padding(
      padding: EdgeInsets.fromLTRB(12, tilesLast ? 8 : 0, 12, 8),
      child: Row(
        children: [
          for (final (i, t) in tiles.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                selected: t.selected,
                child: MenuTile(
                  key: t.key,
                  icon: t.icon,
                  label: t.label,
                  enabled: true,
                  selected: t.selected ?? false,
                  onTap: () => choose(t),
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title case final title?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              title,
              style: TextStyle(
                color: colors.text,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ?header,
        if (tiles.isNotEmpty && !tilesLast) tileRow,
        for (final e in rows) row(e),
        if (tiles.isNotEmpty && tilesLast) tileRow,
        if (danger case final danger?) ...[
          Divider(
            indent: 16,
            endIndent: 16,
            color: colors.mutedText.withValues(alpha: 0.3),
          ),
          row(danger, color: Theme.of(context).colorScheme.error),
        ],
      ],
    );
  }
}

/// One of a menu's big tiles: an icon above a short label; tinted more while
/// [selected].
class MenuTile extends StatelessWidget {
  const MenuTile({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.selected = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final color = enabled ? colors.text : colors.mutedText;
    return Material(
      color: Color.alphaBlend(
        colors.accent.withValues(alpha: selected ? 0.4 : 0.16),
        colors.surface,
      ),
      borderRadius: BorderRadius.circular(colors.radius + 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardRoute<T> extends PopupRoute<T> {
  _CardRoute({
    required this.anchor,
    required this.style,
    required this.cardKey,
    required this.child,
    required this.barrierLabel,
  });

  final Rect anchor;
  final AnimationStyle style;
  final Key cardKey;
  final Widget child;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => style.duration ?? Duration.zero;

  @override
  Duration get reverseTransitionDuration =>
      style.reverseDuration ?? transitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return CustomSingleChildLayout(
      delegate: _CardLayout(anchor),
      // Announced as a menu, as the popup it replaced was.
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: MaterialLocalizations.of(context).popupMenuLabel,
        child: Material(
          key: cardKey,
          color: colors.surface,
          elevation: 8,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(16),
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8, bottom: 8),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: style.curve ?? Curves.linear,
    );
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween(begin: 0.96, end: 1.0).animate(curved),
        alignment: Alignment.topLeft,
        child: child,
      ),
    );
  }
}

/// Places the card at the anchor's bottom-left, flipped left or up when it
/// would leave the screen, then kept [_margin] inside it.
class _CardLayout extends SingleChildLayoutDelegate {
  _CardLayout(this.anchor);

  final Rect anchor;

  static const double _margin = 8;
  static const double _width = 360;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    return BoxConstraints(
      maxWidth: (size.width - 2 * _margin).clamp(0, _width),
      maxHeight: size.height * 0.8,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = anchor.left;
    if (x + child.width > size.width - _margin) x = anchor.right - child.width;
    var y = anchor.bottom;
    if (y + child.height > size.height - _margin) y = anchor.top - child.height;
    double fit(double v, double extent, double room) =>
        v.clamp(_margin, (room - extent - _margin).clamp(_margin, room));
    return Offset(
      fit(x, child.width, size.width),
      fit(y, child.height, size.height),
    );
  }

  @override
  bool shouldRelayout(_CardLayout old) => old.anchor != anchor;
}
