import 'package:flutter/material.dart';

/// The X at the end of a search field: empties it in one tap. Build the
/// field's `suffixIcon` with [SearchClearButton.orNull] so the X shows only
/// while there is text.
class SearchClearButton extends StatelessWidget {
  const SearchClearButton({
    required this.onClear,
    this.color,
    this.size = 20,
    super.key,
  });

  final VoidCallback onClear;
  final Color? color;
  final double size;

  /// The button while [text] is not empty, else null (no suffix).
  static Widget? orNull(
    String text, {
    required VoidCallback onClear,
    Key? key,
    Color? color,
    double size = 20,
  }) => text.isEmpty
      ? null
      : SearchClearButton(key: key, onClear: onClear, color: color, size: size);

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Clear search',
    onPressed: onClear,
    icon: Icon(Icons.close, size: size, color: color),
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.compact,
    mouseCursor: SystemMouseCursors.click,
  );
}
