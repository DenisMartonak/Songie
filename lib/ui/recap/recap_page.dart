import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/log.dart';
import '../../providers.dart';
import '../../recap/recap_cards.dart';
import '../../recap/recap_music.dart';
import '../../recap/recap_providers.dart';
import '../../stats/stats_models.dart';
import '../../theme/app_theme.dart';
import '../motion/motion.dart';
import '../now_playing/wave_background.dart';
import '../shell/title_bar.dart';
import 'recap_card_view.dart';

const String recapLocation = '/recap';

/// The recap fades in over the whole window.
Page<void> recapPage(BuildContext context, GoRouterState state) {
  final duration = Motion.of(context).emphasized;
  return CustomTransitionPage(
    key: state.pageKey,
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    child: const RecapPage(),
  );
}

/// This year in music, card by card (SON-68). Cards move on by themselves; a
/// tap on the right goes on and on the left back, a long press holds.
class RecapPage extends ConsumerStatefulWidget {
  const RecapPage({super.key});

  /// How long a card stays.
  static const Duration cardTime = Duration(seconds: 8);

  @override
  ConsumerState<RecapPage> createState() => _RecapPageState();
}

class _RecapPageState extends ConsumerState<RecapPage>
    with SingleTickerProviderStateMixin {
  late final int _year = ref.read(nowProvider)().year;

  /// How far the current card's time has run.
  late final AnimationController _time =
      AnimationController(vsync: this, duration: RecapPage.cardTime)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed && !_last) _go(_index + 1);
        });
  late final AppLifecycleListener _app;
  late final List<StreamSubscription<void>> _quiet;
  final FocusNode _focus = FocusNode();

  YearStats? _stats;
  List<RecapCard> _cards = const [];
  RecapMusic? _music;

  /// The numbers and the first songs are there.
  bool _ready = false;
  int _index = 0;
  bool _muted = false;

  /// A finger holds the card.
  bool _held = false;

  /// The app is hidden.
  bool _hidden = false;

  /// A call or unplugged headphones stopped it, until the next tap or key.
  bool _stopped = false;

  bool get _last => _index == _cards.length - 1;

  @override
  void initState() {
    super.initState();
    _app = AppLifecycleListener(
      onHide: () {
        _hidden = true;
        unawaited(_music?.pause());
        _run();
      },
      onShow: () {
        _hidden = false;
        if (!_stopped) unawaited(_music?.resume());
        _run();
      },
    );
    _quiet = [
      for (final s in ref.read(recapQuietProvider)()) s.listen((_) => _stop()),
    ];
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final stats = await ref.read(yearStatsProvider(_year).future);
      if (!mounted) return;
      final cards = recapCards(stats);
      setState(() {
        _stats = stats;
        _cards = cards;
      });
      unawaited(_fillPhotos(stats));
      // A room's music goes on, so nothing plays over it.
      final make = ref.read(recapMusicProvider);
      if (make != null && !ref.read(inRoomProvider)) {
        final music = _music = make();
        await music.prepare(
          [for (final c in cards) c.trackId],
          [for (final s in stats.topSongs) s.trackId],
        );
        if (!mounted) return;
      }
    } catch (e, s) {
      AppLog.e('The recap failed to load', e, s);
      if (mounted) _close();
      return;
    }
    setState(() => _ready = true);
    if (!_hidden) unawaited(_music?.show(0));
    _run();
  }

  Future<void> _fillPhotos(YearStats stats) async {
    final photos = ref.read(artistPhotosProvider);
    try {
      await photos.load();
      await photos.fill(stats.topArtists.take(5).toList(), force: true);
    } catch (_) {
      // Photos are a nicety.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void dispose() {
    _app.dispose();
    for (final s in _quiet) {
      unawaited(s.cancel());
    }
    unawaited(_music?.close());
    _time.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Starts or stops the card's time.
  void _run() {
    final runs =
        _ready &&
        !_held &&
        !_hidden &&
        !_stopped &&
        !Motion.of(context).reduced;
    if (!runs) {
      _time.stop();
    } else if (!_time.isAnimating && !_time.isCompleted) {
      unawaited(_time.forward().orCancel.catchError((Object _) {}));
    }
  }

  void _go(int index) {
    if (!_ready || index < 0 || index >= _cards.length) return;
    _time.value = 0;
    setState(() => _index = index);
    unawaited(_music?.show(index));
    _run();
  }

  void _stop() {
    if (!_ready || _stopped) return;
    setState(() => _stopped = true);
    unawaited(_music?.pause());
    _run();
  }

  /// Carries on after a call; false when nothing had stopped it.
  bool _carryOn() {
    if (!_stopped) return false;
    setState(() => _stopped = false);
    unawaited(_music?.resume());
    _run();
    return true;
  }

  void _onTapUp(TapUpDetails details, double width) {
    _focus.requestFocus();
    if (_carryOn()) return;
    _go(details.localPosition.dx < width / 3 ? _index - 1 : _index + 1);
  }

  void _hold(bool held) {
    _held = held;
    _run();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.space:
        if (!_carryOn()) _go(_index + 1);
      case LogicalKeyboardKey.arrowLeft:
        if (!_carryOn()) _go(_index - 1);
      case LogicalKeyboardKey.escape:
        _close();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _close() {
    if (context.canPop()) context.pop();
  }

  void _toggleMuted() {
    setState(() => _muted = !_muted);
    unawaited(_music?.setMuted(_muted));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final motion = Motion.of(context);
    final stats = _stats;
    // Kept, so a card comes in its own colours at once.
    for (final c in _cards) {
      ref.watch(artPaletteProvider(c.artworkRef));
    }
    return Material(
      color: colors.background,
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CoverWaves(
              artworkRef: _cards.elementAtOrNull(_index)?.artworkRef,
              moving: !_stopped,
              fallback: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [colors.nowPlayingTop, colors.nowPlayingBottom],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  if (ref.watch(hasCustomTitleBarProvider)) const TitleBar(),
                  _header(colors),
                  Expanded(
                    child: stats == null || !_ready
                        ? _Loading(year: _year)
                        : LayoutBuilder(
                            builder: (context, constraints) => GestureDetector(
                              key: const Key('recap.cards'),
                              behavior: HitTestBehavior.opaque,
                              onTapUp: (d) => _onTapUp(d, constraints.maxWidth),
                              onLongPressStart: (_) => _hold(true),
                              onLongPressEnd: (_) => _hold(false),
                              onLongPressCancel: () => _hold(false),
                              child: AnimatedSwitcher(
                                duration: motion.standard,
                                child: RecapCardView(
                                  key: ValueKey(_cards[_index].kind),
                                  kind: _cards[_index].kind,
                                  year: stats,
                                ),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
            if (_stopped)
              IgnorePointer(
                child: Center(
                  child: Icon(
                    Icons.play_circle_rounded,
                    key: const Key('recap.stopped'),
                    size: 88,
                    color: colors.text,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(SongiesColors colors) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
    child: Row(
      children: [
        Expanded(
          child: !_ready
              ? const SizedBox.shrink()
              : Semantics(
                  label: 'Card ${_index + 1} of ${_cards.length}',
                  child: Row(
                    children: [
                      for (var i = 0; i < _cards.length; i++)
                        Expanded(child: _bar(i, colors.text)),
                    ],
                  ),
                ),
        ),
        const SizedBox(width: 8),
        // Not focusable: Space and the arrows stay the cards'.
        ExcludeFocus(
          child: Row(
            children: [
              if (_music != null)
                IconButton(
                  key: const Key('recap.mute'),
                  tooltip: _muted ? 'Unmute' : 'Mute',
                  color: colors.text,
                  icon: Icon(
                    _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  ),
                  onPressed: _toggleMuted,
                ),
              IconButton(
                key: const Key('recap.close'),
                tooltip: 'Close',
                color: colors.text,
                icon: const Icon(Icons.close_rounded),
                onPressed: _close,
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _bar(int i, Color color) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: AnimatedBuilder(
        animation: _time,
        builder: (context, _) => LinearProgressIndicator(
          minHeight: 4,
          value: i != _index
              ? (i < _index ? 1 : 0)
              : (Motion.of(context).reduced ? 1 : _time.value),
          color: color,
          backgroundColor: color.withValues(alpha: 0.3),
        ),
      ),
    ),
  );
}

class _Loading extends StatelessWidget {
  const _Loading({required this.year});

  final int year;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return Center(
      child: Column(
        key: const Key('recap.loading'),
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 32,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              color: colors.text,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Getting your $year ready',
            style: TextStyle(
              color: colors.text,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
