import 'dart:math' as math;
import 'dart:ui' show FragmentProgram, FragmentShader;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/log.dart';
import '../../data/settings_repository.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../../theme/contrast.dart';
import '../../theme/cover_palette.dart';
import '../motion/frame_clock.dart';
import '../motion/motion.dart';
import '../motion/visible_ticker.dart';

/// The waves' shader; null where it can't be loaded (a gradient stands in).
final waveProgramProvider = FutureProvider<FragmentProgram?>((ref) async {
  try {
    return await FragmentProgram.fromAsset('shaders/waves.frag');
  } on Object catch (e, s) {
    AppLog.w('Now Playing: the wave shader failed to load', e, s);
    return null;
  }
});

final _movingBackgroundSettingProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watchBool(kMovingPlayerBackground, fallback: true),
);

/// The device-local Moving player background setting. Still until it has
/// loaded, so a device that turned it off never starts moving.
final movingBackgroundProvider = Provider<bool>((ref) {
  final setting = ref.watch(_movingBackgroundSettingProvider);
  return setting.value ?? setting.hasError;
});

/// Now Playing's background: the playing cover's colours in flowing waves, under
/// [waveScrim]. They move while the music plays, unless the setting is off or
/// motion is reduced. Without a cover's colours it shows [fallback].
class WaveBackground extends ConsumerWidget {
  const WaveBackground({required this.fallback, super.key});

  final Widget fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (artRef, playing) = ref.watch(
      playerViewStateProvider.select(
        (s) => (s.value?.current?.artworkRef, s.value?.playing ?? false),
      ),
    );
    return CoverWaves(
      artworkRef: artRef,
      moving: playing && ref.watch(movingBackgroundProvider),
      fallback: fallback,
    );
  }
}

/// The colours of the cover [artworkRef] in waves under [waveScrim], which
/// move while [moving] (never with reduced motion); [fallback] without them.
class CoverWaves extends ConsumerStatefulWidget {
  const CoverWaves({
    required this.artworkRef,
    required this.moving,
    required this.fallback,
    super.key,
  });

  final String? artworkRef;
  final bool moving;
  final Widget fallback;

  @override
  ConsumerState<CoverWaves> createState() => _CoverWavesState();
}

class _CoverWavesState extends ConsumerState<CoverWaves> {
  /// The last cover's colours, kept while the next one's load: the theme's
  /// colours never flash between two songs.
  List<Color>? _waves;

  static List<Color>? _wavesOf(CoverPalette? p) =>
      p == null || p.waves.length != kWaveColors ? null : p.waves;

  @override
  Widget build(BuildContext context) {
    final palette = ref.watch(artPaletteProvider(widget.artworkRef));
    if (!palette.isLoading) _waves = _wavesOf(palette.value);
    final waves = _waves;
    final motion = Motion.of(context);
    final program = ref.watch(waveProgramProvider).value;
    return AnimatedSwitcher(
      duration: motion.emphasized,
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: waves == null
          ? KeyedSubtree(key: const ValueKey('theme'), child: widget.fallback)
          : TweenAnimationBuilder<List<Color>>(
              key: const Key('nowPlaying.waves'),
              tween: _ColorsTween(end: waves),
              duration: motion.colour,
              builder: (context, colors, _) => VisibleTicker(
                active: widget.moving && !motion.reduced,
                child: _Waves(colors: colors, program: program),
              ),
            ),
    );
  }
}

class _ColorsTween extends Tween<List<Color>> {
  _ColorsTween({super.end});

  @override
  List<Color> lerp(double t) => [
    for (var i = 0; i < end!.length; i++) Color.lerp(begin![i], end![i], t)!,
  ];
}

/// Paints the waves, and moves them while its tickers are enabled.
class _Waves extends StatefulWidget {
  const _Waves({required this.colors, required this.program});

  final List<Color> colors;
  final FragmentProgram? program;

  @override
  State<_Waves> createState() => _WavesState();
}

class _WavesState extends State<_Waves> {
  /// How fast the waves move: wave-seconds per second. 1 was too slow to
  /// notice while listening.
  static const double _speed = 2.5;

  /// Seconds the waves have moved; they start in the middle of things.
  final ValueNotifier<double> _time = ValueNotifier(20);
  bool _moving = false;
  FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _shader = widget.program?.fragmentShader();
  }

  @override
  void didUpdateWidget(_Waves old) {
    super.didUpdateWidget(old);
    if (old.program == widget.program) return;
    _shader?.dispose();
    _shader = widget.program?.fragmentShader();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final moving = TickerMode.valuesOf(context).enabled;
    if (moving == _moving) return;
    _moving = moving;
    if (moving) {
      decorationClock.addListener(_tick);
    } else {
      decorationClock.removeListener(_tick);
    }
  }

  void _tick() => _time.value += _speed * FrameClock.seconds;

  @override
  void dispose() {
    decorationClock.removeListener(_tick);
    _time.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    // A layer of its own: the page over it isn't painted again as it moves.
    return RepaintBoundary(
      child: CustomPaint(
        painter: WavePainter(
          time: _time,
          colors: widget.colors,
          scrim: waveScrim(colors, widget.colors),
          shader: _shader,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

@visibleForTesting
class WavePainter extends CustomPainter {
  WavePainter({
    required this.time,
    required this.colors,
    required this.scrim,
    required this.shader,
  }) : super(repaint: time);

  final ValueNotifier<double> time;
  final List<Color> colors;
  final Color scrim;
  final FragmentShader? shader;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final paint = Paint();
    final shader = this.shader;
    if (shader == null) {
      paint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors,
      ).createShader(rect);
    } else {
      var i = 0;
      shader
        ..setFloat(i++, size.width)
        ..setFloat(i++, size.height)
        ..setFloat(i++, time.value);
      for (final c in colors) {
        shader
          ..setFloat(i++, c.r)
          ..setFloat(i++, c.g)
          ..setFloat(i++, c.b);
      }
      paint.shader = shader;
    }
    canvas
      ..drawRect(rect, paint)
      ..drawRect(rect, Paint()..color = scrim);
  }

  @override
  bool shouldRepaint(WavePainter old) =>
      old.colors != colors || old.scrim != scrim || old.shader != shader;
}

/// What lies over the waves so the page's text (and the header's 70 % label)
/// keeps 4.5:1 wherever it is: black under light text, white under dark, and
/// only as much as these [waves] need.
Color waveScrim(SongiesColors colors, List<Color> waves) {
  final lightText =
      contrastRatio(colors.text, Colors.black) >
      contrastRatio(colors.text, Colors.white);
  // The waves mix the colours channel by channel. A mix is never brighter
  // than the brightest of them, but it can be darker than the darkest (red
  // and green make a dark olive), so under dark text the darkest channels
  // count.
  final under = lightText
      ? waves
      : [
          Color.from(
            alpha: 1,
            red: waves.map((c) => c.r).reduce(math.min),
            green: waves.map((c) => c.g).reduce(math.min),
            blue: waves.map((c) => c.b).reduce(math.min),
          ),
        ];
  final shade = lightText ? Colors.black : Colors.white;
  bool readable(Color bg) =>
      contrastRatio(colors.text, bg) >= 4.5 &&
      contrastRatio(Color.alphaBlend(colors.text.withAlpha(179), bg), bg) >=
          4.5;
  for (var step = 0; step < 50; step++) {
    final scrim = shade.withValues(alpha: step / 50);
    if (under.every((c) => readable(Color.alphaBlend(scrim, c)))) return scrim;
  }
  return shade;
}

/// The hardest background the waves can put under [colors]' text, scrim
/// included: that of an all white (or, under dark text, all black) cover.
Color waveWorstCase(SongiesColors colors) {
  final cover =
      contrastRatio(colors.text, Colors.black) >
          contrastRatio(colors.text, Colors.white)
      ? Colors.white
      : Colors.black;
  return Color.alphaBlend(waveScrim(colors, [cover]), cover);
}
