import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/settings_repository.dart';
import '../../player/crossfade.dart';
import '../../player/eq_presets.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../equalizer/equalizer_panel.dart';
import '../widgets/app_menu.dart';
import 'settings_page.dart';

/// The crossfade setting in seconds; 0 is off (SON-12).
final crossfadeSecondsProvider = StreamProvider<int>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watchString(kCrossfadeSeconds)
      .map(crossfadeSecondsFrom),
);

/// What turning crossfade on starts with.
const kDefaultCrossfadeSeconds = 5;

/// Settings → Playback: the equalizer, the playback speed and crossfade.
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
        _Crossfade(colors: colors),
      ],
    );
  }
}

class _Crossfade extends ConsumerWidget {
  const _Crossfade({required this.colors});

  final SongiesColors colors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seconds = ref.watch(crossfadeSecondsProvider).value ?? 0;
    void set(int s) =>
        ref.read(settingsRepositoryProvider).setString(kCrossfadeSeconds, '$s');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const Key('settings.crossfade'),
          secondary: const Icon(Icons.swap_horiz_rounded),
          title: Text('Crossfade', style: TextStyle(color: colors.text)),
          subtitle: Text(
            'Songs fade into the next one as they end. '
            'Not while listening together.',
            style: TextStyle(color: colors.mutedText, fontSize: 12),
          ),
          value: seconds > 0,
          onChanged: (on) => set(on ? kDefaultCrossfadeSeconds : 0),
        ),
        if (seconds > 0)
          Padding(
            padding: const EdgeInsets.only(left: 56, right: 16),
            child: Row(
              children: [
                Expanded(
                  child: Slider(
                    key: const Key('settings.crossfade.seconds'),
                    min: 1,
                    max: kMaxCrossfadeSeconds.toDouble(),
                    divisions: kMaxCrossfadeSeconds - 1,
                    value: seconds.toDouble(),
                    label: '$seconds s',
                    onChanged: (v) => set(v.round()),
                  ),
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    '$seconds s',
                    textAlign: TextAlign.end,
                    style: TextStyle(color: colors.mutedText),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
