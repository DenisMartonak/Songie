import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers.dart';
import '../../recap/recap_providers.dart';
import '../../theme/app_theme.dart';
import '../../theme/contrast.dart';
import '../motion/pressable.dart';
import 'recap_page.dart';

/// The way into this year's recap; nothing while it isn't offered.
class RecapBanner extends ConsumerStatefulWidget {
  const RecapBanner({this.padding = EdgeInsets.zero, super.key});

  /// Around the banner, when there is one.
  final EdgeInsets padding;

  @override
  ConsumerState<RecapBanner> createState() => _RecapBannerState();
}

class _RecapBannerState extends ConsumerState<RecapBanner> {
  late final AppLifecycleListener _app;

  @override
  void initState() {
    super.initState();
    // The app may have been open since before the season.
    _app = AppLifecycleListener(
      onResume: () => ref.invalidate(recapReadyProvider),
    );
  }

  @override
  void dispose() {
    _app.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!(ref.watch(recapReadyProvider).value ?? false)) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final text = readableOn(colors.accent);
    return Padding(
      padding: widget.padding,
      child: Pressable(
        key: const Key('recap.banner'),
        onTap: () => context.push(recapLocation),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.accent,
            borderRadius: BorderRadius.circular(colors.radius),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.graphic_eq_rounded, color: text, size: 28),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your ${ref.watch(nowProvider)().year} in music',
                        style: TextStyle(
                          color: text,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Here until December 31',
                        style: TextStyle(color: text, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: text),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
