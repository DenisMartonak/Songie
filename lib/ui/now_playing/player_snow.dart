import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/settings_repository.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../../theme/contrast.dart';
import '../motion/frame_clock.dart';
import '../motion/motion.dart';
import '../motion/visible_ticker.dart';

/// December 1 to January 6, on the device's calendar.
bool isSnowSeason(DateTime now) =>
    now.month == DateTime.december ||
    (now.month == DateTime.january && now.day <= 6);

/// Whether it is the season for snow. Not kept: an app left open for days
/// reads the date again when the player opens.
final snowSeasonProvider = Provider.autoDispose<bool>(
  (ref) => isSnowSeason(ref.watch(nowProvider)()),
);

final _snowSettingProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watchBool(kPlayerSnow, fallback: true),
);

/// The device-local Snow in the player setting. No snow until it has loaded,
/// so a device that turned it off never sees a flake.
final playerSnowSettingProvider = Provider<bool>((ref) {
  final setting = ref.watch(_snowSettingProvider);
  return setting.value ?? setting.hasError;
});

/// Now Playing's [child] over its [background], with snow between them in its
/// season (SON-70). On a phone the snow is in front of [child] on the first of
/// its [pages], the player, and fades to behind it as the next one, the
/// lyrics, comes in.
class PlayerSnow extends ConsumerStatefulWidget {
  const PlayerSnow({
    required this.background,
    required this.child,
    this.pages,
    super.key,
  });

  final Widget background;
  final Widget child;
  final PageController? pages;

  @override
  ConsumerState<PlayerSnow> createState() => _PlayerSnowState();
}

class _PlayerSnowState extends ConsumerState<PlayerSnow> {
  /// Seconds the snow has fallen; both layers read it, so they show the same
  /// flakes. It starts in the middle of things.
  final ValueNotifier<double> _time = ValueNotifier(60);

  /// How much of the snow is in front of the page: 1 on the phone's player
  /// tab, 0 from the lyrics on (and always on desktop).
  double _front() {
    final pages = widget.pages;
    if (pages == null) return 0;
    final ready =
        pages.positions.length == 1 && pages.position.hasContentDimensions;
    final page = ready ? pages.page! : pages.initialPage.toDouble();
    return 1 - page.clamp(0.0, 1.0);
  }

  double _back() => 1 - _front();

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snows =
        ref.watch(snowSeasonProvider) &&
        ref.watch(playerSnowSettingProvider) &&
        !Motion.of(context).reduced;
    final text = Theme.of(context).extension<SongiesColors>()!.text;
    final lightText =
        contrastRatio(text, Colors.black) > contrastRatio(text, Colors.white);
    final color = lightText ? Colors.white : _onLight;

    Widget layer(String name, double Function() share, double strength) =>
        Positioned.fill(
          child: IgnorePointer(
            child: !snows
                ? null
                // A layer of its own: the page isn't painted again as it falls.
                : RepaintBoundary(
                    key: Key('nowPlaying.snow.$name'),
                    child: CustomPaint(
                      painter: SnowPainter(
                        time: _time,
                        pages: widget.pages,
                        share: share,
                        strength: strength,
                        color: color,
                      ),
                    ),
                  ),
          ),
        );

    // Always the same children, so the page keeps its state when the snow
    // comes or goes.
    return Stack(
      children: [
        Positioned.fill(child: widget.background),
        VisibleTicker(
          active: snows,
          child: _Falling(time: _time),
        ),
        // Fainter under text.
        layer('back', _back, 0.6),
        widget.child,
        layer('front', _front, 1),
      ],
    );
  }
}

/// White flakes don't show on a light page.
const Color _onLight = Color(0xFF8299B8);

/// Moves [time] on while its tickers are enabled. Draws nothing.
class _Falling extends StatefulWidget {
  const _Falling({required this.time});

  final ValueNotifier<double> time;

  @override
  State<_Falling> createState() => _FallingState();
}

class _FallingState extends State<_Falling> {
  bool _falling = false;

  void _tick() => widget.time.value += FrameClock.seconds;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final falling = TickerMode.valuesOf(context).enabled;
    if (falling == _falling) return;
    _falling = falling;
    if (falling) {
      decorationClock.addListener(_tick);
    } else {
      decorationClock.removeListener(_tick);
    }
  }

  @override
  void dispose() {
    decorationClock.removeListener(_tick);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// A size of flake: the small ones look far away, so they are fainter and
/// slower.
typedef _Kind = ({double radius, double alpha, double speed});

/// [_Kind.speed] is in page heights per second.
const List<_Kind> _kinds = [
  (radius: 2.0, alpha: 0.45, speed: 0.030),
  (radius: 3.4, alpha: 0.60, speed: 0.045),
  (radius: 5.2, alpha: 0.75, speed: 0.065),
];

/// The most flakes a page shows; smaller pages show the first of them.
const int _maxFlakes = 160;

/// How far past an edge flakes leave and enter, so none pops in or out.
const double _margin = 12;

/// Each flake's own numbers, 0 to 1: across, down, sway and pace.
final List<(double, double, double, double)> _flakes = () {
  final random = math.Random(70);
  double next() => random.nextDouble();
  return [
    for (var i = 0; i < _maxFlakes; i++) (next(), next(), next(), next()),
  ];
}();

/// Where flake [i] is after [time] seconds on a page of [size]. A fraction of
/// the page, so a resized window moves no flake elsewhere.
@visibleForTesting
Offset flakeAt(int i, double time, Size size) {
  final (across, down, sway, pace) = _flakes[i];
  final speed = _kinds[i % _kinds.length].speed * (0.8 + 0.4 * pace);
  final y = (down + time * speed) % 1.0;
  final swing = math.sin(time * (0.4 + 0.5 * pace) + sway * 2 * math.pi);
  return Offset(
    -_margin + across * (size.width + 2 * _margin) + 10 * swing,
    -_margin + y * (size.height + 2 * _margin),
  );
}

@visibleForTesting
class SnowPainter extends CustomPainter {
  SnowPainter({
    required this.time,
    required this.pages,
    required this.share,
    required this.strength,
    required this.color,
  }) : super(repaint: Listenable.merge([time, pages]));

  final ValueNotifier<double> time;
  final PageController? pages;

  /// How much of the snow this layer shows now, 0 to 1.
  final double Function() share;

  /// How strong the flakes are in this layer at most.
  final double strength;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final opacity = share() * strength;
    if (opacity <= 0 || size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final count = (60 + size.width * size.height / 25000)
        .clamp(60, _maxFlakes)
        .toInt();
    for (var k = 0; k < _kinds.length; k++) {
      final kind = _kinds[k];
      final points = [
        for (var i = k; i < count; i += _kinds.length)
          flakeAt(i, time.value, size),
      ];
      final paint = Paint()..strokeCap = StrokeCap.round;
      // Fainter towards the edge: soft, without a costly blur.
      for (final (radius, alpha) in [(1.0, 0.2), (0.75, 0.35), (0.5, 0.8)]) {
        canvas.drawPoints(
          PointMode.points,
          points,
          paint
            ..strokeWidth = 2 * kind.radius * radius
            ..color = color.withValues(alpha: kind.alpha * alpha * opacity),
        );
      }
    }
  }

  @override
  bool shouldRepaint(SnowPainter old) =>
      old.time != time ||
      old.pages != pages ||
      old.color != color ||
      old.strength != strength;
}
