import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/settings_repository.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../mini_player/mini_player_mode.dart';
import '../mini_player/mini_window.dart';

/// Settings → Appearance: the desktop mini player's look. Hidden where there
/// is no mini player window (Android).
class MiniPlayerSetting extends ConsumerWidget {
  const MiniPlayerSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(hasCustomTitleBarProvider)) return const SizedBox.shrink();
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final style =
        ref.watch(miniPlayerStyleProvider).value ?? MiniPlayerStyle.cover;
    return ListTile(
      title: Text('Mini player', style: TextStyle(color: colors.text)),
      subtitle: Text(
        'Open it from the player bar or with Ctrl+M',
        style: TextStyle(color: colors.mutedText, fontSize: 12),
      ),
      trailing: SegmentedButton<MiniPlayerStyle>(
        key: const Key('settings.miniPlayer'),
        showSelectedIcon: false,
        segments: [
          for (final s in MiniPlayerStyle.values)
            ButtonSegment(value: s, label: Text(s.label)),
        ],
        selected: {style},
        onSelectionChanged: (s) => ref
            .read(settingsRepositoryProvider)
            .setString(kMiniPlayerStyle, s.single.name),
      ),
    );
  }
}
