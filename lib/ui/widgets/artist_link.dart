import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../playlist/song_selection.dart' show selectingClick;
import '../shell/adaptive_shell.dart' show phoneBreakpoint;
import '../ytm/artist_lookup.dart';

/// The first name of an artist line such as "A, B", "A & B" or "A feat. B".
String firstArtistName(String line) =>
    line.split(RegExp(r', | & | feat\. ')).first.trim();

/// An artist line that opens the artist when tapped: [browseId] when known,
/// else the one found for [track], else Search for the first name. Its
/// gesture wins over the row it sits in; the rest of the row is unaffected.
/// [enabled] false shows plain text, and so does the phone layout unless
/// [onPhone] is set: there a stray tap on a song row's artist opened the
/// artist instead of playing the song.
class ArtistLink extends ConsumerStatefulWidget {
  const ArtistLink({
    required this.text,
    this.browseId,
    this.track,
    this.enabled = true,
    this.onPhone = false,
    this.style,
    this.maxLines = 1,
    this.suffix,
    this.onSelectingClick,
    super.key,
  });

  final String text;
  final String? browseId;
  final Track? track;
  final bool enabled;

  /// Whether the link also works in the phone layout (the fullscreen player).
  final bool onPhone;
  final TextStyle? style;
  final int maxLines;

  /// Plain text after the link on the same line (one ellipsis for both), such
  /// as " · album". The link is then a span of that text, so the line lays
  /// out like a single string.
  final String? suffix;

  /// Runs instead of opening the artist on a Ctrl or Shift click, in a list
  /// whose rows those select.
  final VoidCallback? onSelectingClick;

  @override
  ConsumerState<ArtistLink> createState() => _ArtistLinkState();
}

class _ArtistLinkState extends ConsumerState<ArtistLink> {
  bool _hover = false;
  bool _busy = false;
  late final TapGestureRecognizer _tap = TapGestureRecognizer()..onTap = _open;

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final select = widget.onSelectingClick;
    if (select != null && selectingClick) return select();
    if (_busy) return;
    _busy = true;
    try {
      await openArtist(
        context,
        ref,
        browseId: widget.browseId,
        track: widget.track,
        name: firstArtistName(widget.text),
      );
    } finally {
      if (mounted) _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < phoneBreakpoint;
    final enabled = widget.enabled && (widget.onPhone || !phone);
    final suffix = widget.suffix;
    if (suffix != null) {
      final linked = enabled && widget.text.trim().isNotEmpty;
      final base = widget.style ?? DefaultTextStyle.of(context).style;
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: widget.text,
              style: linked && _hover
                  ? base.copyWith(decoration: TextDecoration.underline)
                  : null,
              recognizer: linked ? _tap : null,
              mouseCursor: linked ? SystemMouseCursors.click : null,
              onEnter: linked ? (_) => setState(() => _hover = true) : null,
              onExit: linked ? (_) => setState(() => _hover = false) : null,
            ),
            TextSpan(text: suffix),
          ],
        ),
        maxLines: widget.maxLines,
        overflow: TextOverflow.ellipsis,
        style: widget.style,
      );
    }
    final base = widget.style ?? DefaultTextStyle.of(context).style;
    final text = Text(
      widget.text,
      maxLines: widget.maxLines,
      overflow: TextOverflow.ellipsis,
      style: _hover && enabled
          ? base.copyWith(decoration: TextDecoration.underline)
          : widget.style,
    );
    if (!enabled || widget.text.trim().isEmpty) return text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _open,
        child: text,
      ),
    );
  }
}
