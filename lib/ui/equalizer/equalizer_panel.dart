import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/settings_repository.dart';
import '../../player/eq_presets.dart';
import '../../player/player_service.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../../theme/contrast.dart';
import '../widgets/app_menu.dart';
import '../widgets/name_dialog.dart';

/// Opens the equalizer: a card at [anchor] (a desktop button), or a sheet.
Future<void> showEqualizer(BuildContext context, {Rect? anchor}) =>
    showMenuPanel<void>(
      context,
      anchor: anchor,
      tall: true,
      sheetKey: const Key('eq.sheet'),
      cardKey: const Key('eq.card'),
      child: const EqualizerPanel(),
    );

/// Opens the equalizer at itself; tinted while it is on or the speed isn't 1.
class EqualizerButton extends ConsumerWidget {
  const EqualizerButton({this.iconSize = 20, this.color, super.key});

  final double iconSize;

  /// While nothing is changed; the theme's muted text by default.
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final speed = ref.watch(
      playerStateProvider.select((s) => s.value?.speed ?? 1),
    );
    final active = ref.watch(eqProvider).on || speed != 1;
    return IconButton(
      tooltip: 'Equalizer',
      iconSize: iconSize,
      color: active ? colors.accent : color ?? colors.mutedText,
      icon: const Icon(Icons.tune_rounded),
      onPressed: () => showEqualizer(context, anchor: menuAnchorOf(context)),
    );
  }
}

/// The equalizer (SON-8): its switch, the presets in tabs with the user's own
/// last, ten band sliders, and the playback speed. Everything is about this
/// device's own sound and is heard at once.
class EqualizerPanel extends ConsumerStatefulWidget {
  const EqualizerPanel({super.key});

  @override
  ConsumerState<EqualizerPanel> createState() => _EqualizerPanelState();
}

class _EqualizerPanelState extends ConsumerState<EqualizerPanel> {
  /// The tab shown; null is Mine.
  late EqGroup? _tab = _tabOf(ref.read(eqProvider));

  /// Where the bands in use come from, else the first tab.
  EqGroup? _tabOf(EqSettings s) {
    final mine = ref.read(myEqPresetsProvider).value ?? const [];
    if (s.preset case final p?) return p.group;
    return mine.any((p) => listEquals(p.gains, s.gains))
        ? null
        : EqGroup.enhance;
  }

  Future<void> _storeMine(List<MyEqPreset> presets) => ref
      .read(settingsRepositoryProvider)
      .setString(
        kMyEqPresets,
        presets.isEmpty ? null : encodeMyEqPresets(presets),
      );

  Future<void> _save(List<MyEqPreset> mine) async {
    final gains = ref.read(eqProvider).gains;
    final name = await showPlaylistNameDialog(
      context,
      title: 'Save preset',
      confirmLabel: 'Save',
    );
    if (name == null || !mounted) return;
    // The same name again replaces it.
    await _storeMine([
      for (final p in mine)
        if (p.name != name) p,
      (name: name, gains: gains),
    ]);
    if (mounted) setState(() => _tab = null);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final settings = ref.watch(eqProvider);
    final eq = ref.read(eqProvider.notifier);
    final mine = ref.watch(myEqPresetsProvider).value ?? const <MyEqPreset>[];
    final current = mine
        .where((p) => listEquals(p.gains, settings.gains))
        .firstOrNull;
    final flat = listEquals(settings.gains, kEqFlat);
    final name = flat
        ? 'Flat'
        : settings.preset?.label ?? current?.name ?? 'Custom';
    final tab = _tab;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Equalizer',
                      style: TextStyle(
                        color: colors.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'Shape the sound band by band',
                      style: TextStyle(color: colors.mutedText, fontSize: 13),
                    ),
                  ],
                ),
              ),
              Semantics(
                label: 'Equalizer',
                child: Switch(
                  key: const Key('eq.switch'),
                  value: settings.on,
                  onChanged: eq.setOn,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _Tabs(selected: tab, onSelect: (t) => setState(() => _tab = t)),
          const SizedBox(height: 8),
          if (tab != null)
            _Grid(
              children: [
                for (final p in tab.presets)
                  _PresetButton(
                    key: Key('eq.preset.${p.name}'),
                    label: p.label,
                    selected: listEquals(p.gains, settings.gains),
                    onTap: () => eq.setGains(p.gains),
                  ),
              ],
            )
          else if (mine.isEmpty)
            SizedBox(
              height: _PresetButton.height * 2,
              child: Center(
                child: Text(
                  'Move the bands, then tap Save to keep your own preset',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.mutedText, fontSize: 13),
                ),
              ),
            )
          else
            _Grid(
              children: [
                for (final p in mine)
                  _PresetButton(
                    key: Key('eq.mine.${p.name}'),
                    label: p.name,
                    selected: listEquals(p.gains, settings.gains),
                    onTap: () => eq.setGains(p.gains),
                    onDelete: () => _storeMine([
                      for (final o in mine)
                        if (o.name != p.name) o,
                    ]),
                  ),
              ],
            ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  key: const Key('eq.name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: settings.on ? colors.text : colors.mutedText,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                key: const Key('eq.reset'),
                onPressed: flat ? null : () => eq.setGains(kEqFlat),
                child: const Text('Reset'),
              ),
              TextButton(
                key: const Key('eq.save'),
                onPressed: flat || settings.preset != null || current != null
                    ? null
                    : () => _save(mine),
                child: const Text('Save'),
              ),
            ],
          ),
          Row(
            children: [
              for (var i = 0; i < kEqBandsHz.length; i++)
                Expanded(
                  child: _Band(
                    index: i,
                    db: settings.gains[i],
                    on: settings.on,
                    onChanged: (db, {required store}) =>
                        eq.setBand(i, db, store: store),
                  ),
                ),
            ],
          ),
          const _Speed(),
        ],
      ),
    );
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.selected, required this.onSelect});

  final EqGroup? selected;
  final ValueChanged<EqGroup?> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.text.withAlpha(16),
        borderRadius: BorderRadius.circular(colors.radius + 4),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          children: [
            for (final group in <EqGroup?>[...EqGroup.values, null])
              Expanded(
                child: Semantics(
                  selected: group == selected,
                  button: true,
                  child: Material(
                    color: group == selected
                        ? colors.text.withAlpha(36)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(colors.radius + 2),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: Key('eq.tab.${group?.name ?? 'mine'}'),
                      onTap: () => onSelect(group),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 8,
                          horizontal: 2,
                        ),
                        child: Text(
                          group?.label ?? 'Mine',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: group == selected
                                ? colors.text
                                : colors.mutedText,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// [children] three to a row.
class _Grid extends StatelessWidget {
  const _Grid({required this.children});

  final List<Widget> children;

  static const int _columns = 3;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < children.length; i += _columns)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            spacing: 6,
            children: [
              for (var j = i; j < i + _columns; j++)
                Expanded(
                  child: j < children.length
                      ? children[j]
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        ),
    ],
  );
}

class _PresetButton extends StatelessWidget {
  const _PresetButton({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onDelete,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// For the user's own presets.
  final VoidCallback? onDelete;

  static const double height = 38;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final background = selected ? colors.accent : colors.text.withAlpha(20);
    final foreground = selected
        ? readableOn(colors.accent, preferred: Colors.white)
        : colors.text;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(colors.radius + 2),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: height),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: 6,
                      right: onDelete == null ? 6 : 0,
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (onDelete != null)
                  SizedBox.square(
                    dimension: 32,
                    child: IconButton(
                      tooltip: 'Delete $label',
                      padding: EdgeInsets.zero,
                      iconSize: 16,
                      color: foreground,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: onDelete,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "+3", "0", "−2".
String eqDbText(double db) {
  final n = db.round();
  return n == 0 ? '0' : '${n > 0 ? '+' : '−'}${n.abs()}';
}

/// "32", "1k", as the band is labelled.
String eqBandText(int hz) => switch (hz) {
  31 => '32',
  62 => '64',
  >= 1000 => '${hz ~/ 1000}k',
  _ => '$hz',
};

/// A slider track filled from its middle (0 dB) to the thumb.
class CenteredTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const CenteredTrackShape();

  /// The filled part of [track] with the thumb at [thumbX].
  static Rect fill(Rect track, double thumbX) {
    final middle = track.center.dx;
    return Rect.fromLTRB(
      thumbX < middle ? thumbX : middle,
      track.top,
      thumbX < middle ? middle : thumbX,
      track.bottom,
    );
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 0,
  }) {
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final radius = Radius.circular(track.height / 2);
    context.canvas
      ..drawRRect(
        RRect.fromRectAndRadius(track, radius),
        Paint()..color = sliderTheme.inactiveTrackColor!,
      )
      ..drawRect(
        fill(track, thumbCenter.dx),
        Paint()..color = sliderTheme.activeTrackColor!,
      );
  }
}

/// One band: its gain, a vertical slider and its frequency.
class _Band extends StatelessWidget {
  const _Band({
    required this.index,
    required this.db,
    required this.on,
    required this.onChanged,
  });

  final int index;
  final double db;
  final bool on;
  final void Function(double db, {required bool store}) onChanged;

  static const double _height = 140;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final hz = kEqBandsHz[index];
    final label = TextStyle(
      color: on && db != 0 ? colors.text : colors.mutedText,
      fontSize: 11,
      fontWeight: FontWeight.w600,
    );
    Widget text(String s, {Key? key}) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(s, key: key, maxLines: 1, style: label),
    );
    return Column(
      children: [
        text(eqDbText(db), key: Key('eq.db.$index')),
        SizedBox(
          height: _height,
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                trackShape: const CenteredTrackShape(),
                activeTrackColor: on ? colors.accent : colors.mutedText,
                inactiveTrackColor: colors.text.withAlpha(40),
                thumbColor: on ? colors.text : colors.mutedText,
                activeTickMarkColor: Colors.transparent,
                inactiveTickMarkColor: Colors.transparent,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: Slider(
                key: Key('eq.band.$index'),
                min: -kEqMaxDb,
                max: kEqMaxDb,
                divisions: (2 * kEqMaxDb).round(),
                value: db,
                semanticFormatterCallback: (v) =>
                    '$hz hertz, ${v.round()} decibels',
                onChanged: (v) => onChanged(v.roundToDouble(), store: false),
                onChangeEnd: (v) => onChanged(v.roundToDouble(), store: true),
              ),
            ),
          ),
        ),
        text(eqBandText(hz)),
      ],
    );
  }
}

/// How fast songs play on this device. Not while it controls another one, nor
/// in a Listen together room (everyone follows at 1.0).
class _Speed extends ConsumerWidget {
  const _Speed();

  static const double _step = 0.05;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(inRoomProvider) ||
        ref.watch(remoteLinkProvider).value != null) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final speed = ref.watch(
      playerStateProvider.select((s) => s.value?.speed ?? 1.0),
    );
    final player = ref.read(playerServiceProvider);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Icon(Icons.speed_rounded, size: 20, color: colors.mutedText),
          const SizedBox(width: 8),
          Text(
            'Speed',
            style: TextStyle(
              color: colors.text,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          Expanded(
            child: Slider(
              key: const Key('eq.speed'),
              min: PlayerService.minSpeed,
              max: PlayerService.maxSpeed,
              value: speed,
              semanticFormatterCallback: (v) => '${v.toStringAsFixed(2)} times',
              onChanged: (v) => player.setSpeed((v / _step).round() * _step),
            ),
          ),
          TextButton(
            key: const Key('eq.speed.reset'),
            onPressed: speed == 1 ? null : () => player.setSpeed(1),
            child: Text('${speed.toStringAsFixed(2)}×'),
          ),
        ],
      ),
    );
  }
}
