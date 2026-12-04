import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../widgets/search_clear_button.dart';

/// The desktop layout's one search field (key `shell.search`): in the
/// sidebar, or above the Search page while the sidebar is collapsed. Its X
/// (key `shell.search.clear`) empties the query and keeps the current page;
/// while empty, a badge shows the shortcut where there is a keyboard for it.
class ShellSearchField extends ConsumerWidget {
  const ShellSearchField({
    required this.controller,
    required this.focusNode,
    required this.onTap,
    required this.onChanged,
    required this.onTapOutside,
    super.key,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onTap;

  /// Called as the query changes, and when it is submitted.
  final ValueChanged<String> onChanged;
  final VoidCallback onTapOutside;

  /// Widest the field grows above the Search page.
  static const double maxWidth = 520;
  static const double height = 40;

  void _clear(WidgetRef ref) {
    controller.clear();
    // Not onChanged: that opens Search, and clearing should stay put.
    ref.read(searchQueryProvider.notifier).set('');
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    // The windows with their own title bar are the desktop ones.
    final showShortcut = ref.watch(hasCustomTitleBarProvider);
    return SizedBox(
      height: height,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) =>
            _field(ref, value.text, colors, showShortcut),
      ),
    );
  }

  Widget _field(
    WidgetRef ref,
    String text,
    SongiesColors colors,
    bool showShortcut,
  ) {
    OutlineInputBorder border(BorderSide side) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(colors.radius),
      borderSide: side,
    );
    return TextField(
      key: const Key('shell.search'),
      controller: controller,
      focusNode: focusNode,
      // The shell hands focus back while Search opens; selecting all then
      // would let the next letter replace the first. Ctrl+K selects itself.
      selectAllOnFocus: false,
      onTap: onTap,
      onChanged: onChanged,
      onSubmitted: onChanged,
      onTapOutside: (_) => onTapOutside(),
      textInputAction: TextInputAction.search,
      style: TextStyle(color: colors.text, fontSize: 13.5),
      cursorColor: colors.accent,
      cursorHeight: 18,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: colors.text.withAlpha(13),
        hintText: 'Search songs, playlists',
        hintMaxLines: 1,
        hintStyle: TextStyle(color: colors.mutedText, fontSize: 13.5),
        prefixIcon: Icon(Icons.search, size: 20, color: colors.mutedText),
        prefixIconConstraints: const BoxConstraints(minWidth: 42),
        suffixIcon:
            SearchClearButton.orNull(
              text,
              key: const Key('shell.search.clear'),
              onClear: () => _clear(ref),
              color: colors.mutedText,
              size: 18,
            ) ??
            (showShortcut ? _ShortcutBadge(colors: colors) : null),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 36,
          minHeight: 20,
        ),
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        border: border(BorderSide.none),
        enabledBorder: border(BorderSide.none),
        focusedBorder: border(BorderSide(color: colors.accent)),
      ),
    );
  }
}

/// "Ctrl K" in a thin outline; clicks go through to the field.
class _ShortcutBadge extends StatelessWidget {
  const _ShortcutBadge({required this.colors});

  final SongiesColors colors;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Padding(
      padding: const EdgeInsets.only(left: 6, right: 10),
      child: DecoratedBox(
        key: const Key('shell.search.shortcut'),
        decoration: BoxDecoration(
          border: Border.all(color: colors.text.withAlpha(31)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: Text(
            'Ctrl K',
            style: TextStyle(color: colors.mutedText, fontSize: 10.5),
          ),
        ),
      ),
    ),
  );
}
