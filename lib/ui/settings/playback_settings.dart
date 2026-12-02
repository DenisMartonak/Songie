import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/eq_presets.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../equalizer/equalizer_panel.dart';
import '../widgets/app_menu.dart';
import 'settings_page.dart';

/// Settings → Playback: the equalizer and the playback speed.
class PlaybackSettingsSection extends ConsumerWidget {
  const PlaybackSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final eq = ref.watch(eqProvider);
    final mine = ref.watch(myEqPresetsProvider).value ?? const <MyEqPreset>[];
    final speed = ref.watch(
      playerStateProvider.select((s) => s.value?.speed ?? 1.0),
    );
    final sound = !eq.on || listEquals(eq.gains, kEqFlat)
        ? 'Off'
        : eq.preset?.label ??
              mine
                  .where((p) => listEquals(p.gains, eq.gains))
                  .firstOrNull
                  ?.name ??
              'Custom';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsSectionTitle('Playback'),
        Builder(
          builder: (context) => ListTile(
            key: const Key('settings.equalizer'),
            leading: const Icon(Icons.equalizer_rounded),
            title: Text(
              'Equalizer and speed',
              style: TextStyle(color: colors.text),
            ),
            subtitle: Text(
              speed == 1 ? sound : '$sound · ${speed.toStringAsFixed(2)}×',
              style: TextStyle(color: colors.mutedText),
            ),
            onTap: () => showEqualizer(context, anchor: menuAnchorOf(context)),
          ),
        ),
      ],
    );
  }
}
