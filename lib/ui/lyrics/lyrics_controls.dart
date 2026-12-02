import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/settings_repository.dart';
import '../../providers.dart';
import '../../remote/remote_controller.dart' show kRemoteUnknownSource;
import '../../theme/app_theme.dart';
import '../../theme/font_service.dart';

/// One step of the lyrics timing nudge.
const Duration lyricsOffsetStep = Duration(milliseconds: 100);

/// The furthest the nudge goes either way.
const Duration lyricsOffsetLimit = Duration(seconds: 30);

/// The fonts the lyrics picker cycles through: the theme's own (when it is
/// not one of them), then the bundled ones.
List<String> lyricsFonts(String themeFamily) => [
  if (!FontService.bundled.contains(themeFamily)) themeFamily,
  ...FontService.bundled,
];

/// "0.0 s", "+0.3 s", "−1.2 s".
String lyricsOffsetText(Duration offset) {
  final tenths = (offset.inMilliseconds / 100).round();
  if (tenths == 0) return '0.0 s';
  final sign = tenths > 0 ? '+' : '−';
  final abs = tenths.abs();
  return '$sign${abs ~/ 10}.${abs % 10} s';
}

/// The lyrics font picker (‹ name n/N ›) and the playing song's timing nudge
/// (− 0.0 s +), both kept on this device.
class LyricsControls extends ConsumerWidget {
  const LyricsControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final themeFamily =
        Theme.of(context).textTheme.bodyLarge?.fontFamily ?? 'Inter';
    final fonts = lyricsFonts(themeFamily);
    final stored = ref.watch(lyricsFontProvider).value;
    final font = fonts.contains(stored) ? stored! : themeFamily;
    final index = fonts.indexOf(font);
    void pick(int step) {
      final next = fonts[(index + step) % fonts.length];
      ref
          .read(settingsRepositoryProvider)
          .setString(kLyricsFont, next == themeFamily ? null : next);
    }

    final track = ref.watch(
      playerViewStateProvider.select((s) => s.value?.current),
    );
    final trackId = track == null || track.source == kRemoteUnknownSource
        ? null
        : track.id;
    final offset = trackId == null
        ? Duration.zero
        : ref.watch(lyricsOffsetProvider(trackId)).value ?? Duration.zero;
    void nudge(int steps) {
      if (trackId == null) return;
      var next = offset + lyricsOffsetStep * steps;
      if (next > lyricsOffsetLimit) next = lyricsOffsetLimit;
      if (next < -lyricsOffsetLimit) next = -lyricsOffsetLimit;
      ref
          .read(settingsRepositoryProvider)
          .setString(
            '$kLyricsOffsetPrefix$trackId',
            next == Duration.zero ? null : '${next.inMilliseconds}',
          );
    }

    final label = TextStyle(
      color: colors.text,
      fontSize: 13,
      fontWeight: FontWeight.w700,
    );
    final muted = TextStyle(color: colors.text.withAlpha(166), fontSize: 11);
    Widget button(
      String key,
      IconData icon,
      String tooltip,
      VoidCallback? onPressed,
    ) => IconButton(
      key: Key(key),
      tooltip: tooltip,
      iconSize: 18,
      visualDensity: VisualDensity.compact,
      color: colors.text,
      onPressed: onPressed,
      icon: Icon(icon),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.text_fields_rounded, size: 18, color: colors.text),
        button(
          'lyrics.font.previous',
          Icons.chevron_left_rounded,
          'Previous lyrics font',
          () => pick(-1),
        ),
        Flexible(
          child: Text.rich(
            key: const Key('lyrics.font'),
            TextSpan(
              children: [
                TextSpan(
                  text: font,
                  style: label.copyWith(fontFamily: font),
                ),
                TextSpan(text: '  ${index + 1}/${fonts.length}', style: muted),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        button(
          'lyrics.font.next',
          Icons.chevron_right_rounded,
          'Next lyrics font',
          () => pick(1),
        ),
        Container(
          width: 1,
          height: 18,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          color: colors.text.withAlpha(51),
        ),
        button(
          'lyrics.offset.later',
          Icons.remove_rounded,
          'Show lyrics later',
          trackId == null ? null : () => nudge(-1),
        ),
        Icon(Icons.timer_outlined, size: 15, color: colors.text),
        const SizedBox(width: 4),
        Text(
          lyricsOffsetText(offset),
          key: const Key('lyrics.offset'),
          style: label.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        button(
          'lyrics.offset.sooner',
          Icons.add_rounded,
          'Show lyrics sooner',
          trackId == null ? null : () => nudge(1),
        ),
      ],
    );
  }
}
