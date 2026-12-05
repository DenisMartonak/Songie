import 'package:flutter/material.dart';

import '../motion/motion.dart';
import 'steady_track_shape.dart';

/// A slider whose track thickens from 4 to 6 px, and whose thumb appears,
/// while the mouse is over it (or it is being dragged); one [Motion.quick]
/// transition each way.
class HoverSlider extends StatefulWidget {
  const HoverSlider({
    required this.theme,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.dragging = false,
    this.sliderKey,
    this.semanticLabel,
    super.key,
  });

  static const double _restTrack = 4;
  static const double _hoverTrack = 6;
  static const double _thumbRadius = 6;

  /// Colours and shapes; track height and thumb are set here.
  final SliderThemeData theme;
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  /// Keeps the hover look while a drag is in progress.
  final bool dragging;

  /// The key of the [Slider] inside.
  final Key? sliderKey;

  /// What the slider sets, for screen readers; null where it is plain from
  /// what is around it.
  final String? semanticLabel;

  @override
  State<HoverSlider> createState() => _HoverSliderState();
}

class _HoverSliderState extends State<HoverSlider> {
  bool _hovered = false;

  void _setHovered(bool hovered) {
    if (hovered != _hovered) setState(() => _hovered = hovered);
  }

  @override
  Widget build(BuildContext context) {
    final lifted = _hovered || widget.dragging;
    return MouseRegion(
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: lifted ? 1 : 0),
        duration: Motion.of(context).quick,
        builder: (context, t, _) => SliderTheme(
          data: widget.theme.copyWith(
            trackHeight:
                HoverSlider._restTrack +
                (HoverSlider._hoverTrack - HoverSlider._restTrack) * t,
            thumbShape: RoundSliderThumbShape(
              enabledThumbRadius: HoverSlider._thumbRadius * t,
              disabledThumbRadius: 0,
              elevation: 0,
              pressedElevation: 0,
            ),
            overlayShape: SliderComponentShape.noOverlay,
            // The bar keeps its length when the thumb appears.
            trackShape: const SteadyTrackShape(),
          ),
          child: Semantics(
            label: widget.semanticLabel,
            child: Slider(
              key: widget.sliderKey,
              value: widget.value,
              onChanged: widget.onChanged,
              onChangeEnd: widget.onChangeEnd,
            ),
          ),
        ),
      ),
    );
  }
}
