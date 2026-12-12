import 'dart:async';

import 'package:flutter/foundation.dart';

/// Ticks 30 times a second while anyone listens: plenty for slow decoration.
/// A timer rather than a ticker, which would draw at the screen's full rate.
///
/// Share [decorationClock]: animations that tick together are drawn in the
/// same frame, while two timers of their own could draw twice as many.
class FrameClock extends ChangeNotifier {
  static const Duration frame = Duration(milliseconds: 33);

  /// [frame] in seconds.
  static const double seconds = 0.033;

  Timer? _timer;

  @visibleForTesting
  bool get running => _timer != null;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _timer ??= Timer.periodic(frame, (_) => notifyListeners());
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// The clock Now Playing's waves and snow share.
final FrameClock decorationClock = FrameClock();
