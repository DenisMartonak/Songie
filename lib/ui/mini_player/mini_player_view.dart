import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart' show Track;
import '../../providers.dart';
import '../../room/room_protocol.dart' show RoomRole;
import '../../theme/app_theme.dart';
import '../motion/motion.dart';
import '../room/room_button.dart'
    show roomGuestHeldProvider, roomGuestRoleProvider;
import '../widgets/artwork.dart';
import '../widgets/hover_slider.dart';
import 'mini_player_mode.dart';
import 'mini_window.dart';

/// The mini player's whole window: the cover and the song's name; under the
/// mouse also the controls. Anywhere else it drags the window, and a
/// double-click goes back to the big one.
class MiniPlayerView extends ConsumerStatefulWidget {
  const MiniPlayerView({required this.style, super.key});

  final MiniPlayerStyle style;

  @override
  ConsumerState<MiniPlayerView> createState() => _MiniPlayerViewState();
}

class _MiniPlayerViewState extends ConsumerState<MiniPlayerView> {
  bool _hovered = false;

  /// Keeps the controls while the seek bar is dragged past the window's edge.
  bool _seeking = false;

  void _back() => unawaited(ref.read(miniPlayerOpenProvider.notifier).close());

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final track = ref.watch(
      playerViewStateProvider.select((s) => s.value?.current),
    );
    final inputs = ref.read(playerInputsProvider);
    final shown = _hovered || _seeking;
    final cover = widget.style == MiniPlayerStyle.cover;
    // Large text has no room to grow into here.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      // The slider wants an overlay, and this is outside the app's.
      child: Overlay.wrap(
        child: Material(
          color: colors.surface,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space):
                  inputs.togglePlay,
              const SingleActivator(
                LogicalKeyboardKey.arrowRight,
                control: true,
              ): inputs.next,
              const SingleActivator(
                LogicalKeyboardKey.arrowLeft,
                control: true,
              ): inputs.previous,
            },
            child: Focus(
              autofocus: true,
              child: MouseRegion(
                onEnter: (_) => setState(() => _hovered = true),
                onExit: (_) => setState(() => _hovered = false),
                child: cover
                    ? _cover(colors, track, shown)
                    : _bar(colors, track, shown),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cover(SongiesColors colors, Track? track, bool shown) {
    // On the cover, text and buttons are white in every theme.
    const ink = Colors.white;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (track != null)
          LayoutBuilder(
            builder: (context, box) => FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: Artwork(
                track.artworkRef,
                size: math.max(1, box.biggest.longestSide),
                radius: 0,
                seed: track.id,
              ),
            ),
          ),
        _Fade(
          shown: shown,
          child: const ColoredBox(color: Color(0x7A000000)),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(0, 0.3),
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xC7000000)],
            ),
          ),
        ),
        // Behind the controls: its double-click would hold back theirs.
        _DragLayer(onDoubleTap: _back),
        AnimatedPositioned(
          duration: Motion.of(context).quick,
          left: 14,
          right: 14,
          bottom: shown && track != null ? 30 : 12,
          child: IgnorePointer(
            child: _Name(track: track, color: ink),
          ),
        ),
        _Controls(
          shown: shown,
          child: Stack(
            children: [
              if (track != null) ...[
                const Center(child: _Transport(color: ink)),
                Positioned(left: 14, right: 14, bottom: 6, child: _seek(ink)),
              ],
              Positioned(
                top: 6,
                right: 6,
                child: _WindowButtons(color: ink, onBack: _back),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bar(SongiesColors colors, Track? track, bool shown) {
    final motion = Motion.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final art = track == null ? 0.0 : box.maxHeight;
        final controls = track == null ? 64.0 : 184.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            _DragLayer(onDoubleTap: _back),
            if (track != null)
              Positioned(
                left: 0,
                top: 0,
                child: IgnorePointer(
                  child: Artwork(
                    track.artworkRef,
                    size: art,
                    radius: 0,
                    seed: track.id,
                  ),
                ),
              ),
            AnimatedPositioned(
              duration: motion.quick,
              left: art + 14,
              right: shown ? controls + 8 : 14,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _Name(track: track, color: colors.text),
                ),
              ),
            ),
            _Controls(
              shown: shown,
              child: Stack(
                children: [
                  Positioned(
                    right: 4,
                    top: 0,
                    bottom: 0,
                    child: Row(
                      children: [
                        if (track != null) _Transport(color: colors.text),
                        const SizedBox(width: 4),
                        _WindowButtons(color: colors.text, onBack: _back),
                      ],
                    ),
                  ),
                  if (track != null)
                    Positioned(
                      left: art,
                      right: 0,
                      bottom: 0,
                      child: _seek(colors.text),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _seek(Color color) =>
      _SeekBar(color: color, onDragging: (on) => setState(() => _seeking = on));
}

/// Drags the window; a double-click calls [onDoubleTap].
class _DragLayer extends ConsumerWidget {
  const _DragLayer({required this.onDoubleTap});

  final VoidCallback onDoubleTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) => GestureDetector(
    key: const Key('mini.drag'),
    behavior: HitTestBehavior.opaque,
    onPanStart: (_) => unawaited(ref.read(miniWindowProvider).startDragging()),
    onDoubleTap: onDoubleTap,
  );
}

/// The song's name; the app's when there is none.
class _Name extends StatelessWidget {
  const _Name({required this.track, required this.color});

  final Track? track;
  final Color color;

  @override
  Widget build(BuildContext context) => Text(
    track?.title ?? 'Songies',
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w600),
  );
}

class _Fade extends StatelessWidget {
  const _Fade({required this.shown, required this.child, super.key});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: shown ? 1 : 0,
    duration: Motion.of(context).quick,
    // Screen readers have no mouse to bring them out with.
    alwaysIncludeSemantics: true,
    child: child,
  );
}

/// What only shows under the mouse. It takes no clicks while hidden, and no
/// focus ever, so Space always plays and pauses.
class _Controls extends StatelessWidget {
  const _Controls({required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !shown,
    child: ExcludeFocus(
      child: _Fade(key: const Key('mini.controls'), shown: shown, child: child),
    ),
  );
}

class _Transport extends ConsumerWidget {
  const _Transport({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerViewProvider);
    final playing = ref.watch(
      playerViewStateProvider.select((s) => s.value?.playing ?? false),
    );
    // As in the player bar: a room's guest needs Full control, but one
    // holding quiet can always play again to rejoin.
    final role = ref.watch(roomGuestRoleProvider);
    final control = role == null || role == RoomRole.full;
    final held = ref.watch(roomGuestHeldProvider);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _MiniButton(
          key: const Key('mini.previous'),
          icon: Icons.skip_previous_rounded,
          label: 'Previous',
          color: color,
          onPressed: control ? player.previous : null,
        ),
        _MiniButton(
          key: const Key('mini.playPause'),
          icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          label: playing ? 'Pause' : 'Play',
          color: color,
          iconSize: 28,
          onPressed: control || held ? player.togglePlay : null,
        ),
        _MiniButton(
          key: const Key('mini.next'),
          icon: Icons.skip_next_rounded,
          label: 'Next',
          color: color,
          onPressed: control ? player.next : null,
        ),
      ],
    );
  }
}

class _WindowButtons extends ConsumerWidget {
  const _WindowButtons({required this.color, required this.onBack});

  final Color color;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _MiniButton(
        key: const Key('mini.back'),
        icon: Icons.open_in_full_rounded,
        label: 'Back to Songies',
        color: color,
        size: 28,
        iconSize: 15,
        onPressed: onBack,
      ),
      _MiniButton(
        key: const Key('mini.close'),
        icon: Icons.close_rounded,
        label: 'Close Songies',
        color: color,
        size: 28,
        iconSize: 17,
        onPressed: ref.read(windowControlsProvider).close,
      ),
    ],
  );
}

/// An icon button without a tooltip: one wouldn't fit in the window.
class _MiniButton extends StatelessWidget {
  const _MiniButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onPressed,
    this.size = 36,
    this.iconSize = 24,
    super.key,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) => IconButton(
    padding: EdgeInsets.zero,
    constraints: BoxConstraints.tightFor(width: size, height: size),
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    iconSize: iconSize,
    color: color,
    disabledColor: color.withAlpha(90),
    icon: Icon(icon, semanticLabel: label),
    onPressed: onPressed,
  );
}

class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar({required this.color, required this.onDragging});

  final Color color;
  final ValueChanged<bool> onDragging;

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  /// The slider's value while the user drags; null otherwise.
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final state = ref.watch(playerViewStateProvider).value;
    final total = state?.duration ?? Duration.zero;
    final role = ref.watch(roomGuestRoleProvider);
    final canSeek =
        total > Duration.zero && (role == null || role == RoomRole.full);
    final fraction = total > Duration.zero
        ? (state!.position.inMilliseconds / total.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    final rest = widget.color.withAlpha(71);
    return SizedBox(
      height: 16,
      child: HoverSlider(
        sliderKey: const Key('mini.seek'),
        semanticLabel: 'Position',
        dragging: _drag != null,
        theme: SliderTheme.of(context).copyWith(
          activeTrackColor: colors.accent,
          inactiveTrackColor: rest,
          thumbColor: widget.color,
          disabledThumbColor: Colors.transparent,
          disabledActiveTrackColor: colors.accent,
          disabledInactiveTrackColor: rest,
        ),
        value: _drag ?? fraction,
        onChanged: canSeek
            ? (v) {
                if (_drag == null) widget.onDragging(true);
                setState(() => _drag = v);
              }
            : null,
        onChangeEnd: (v) {
          setState(() => _drag = null);
          widget.onDragging(false);
          ref.read(playerViewProvider).seek(total * v);
        },
      ),
    );
  }
}
