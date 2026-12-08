import 'dart:math' as math;

/// How often the volumes move during a fade. No timer runs otherwise.
const Duration kFadeTick = Duration(milliseconds: 50);

/// How fast an outgoing song is silenced when the user acts mid-fade.
const Duration kCutRamp = Duration(milliseconds: 100);

/// The fade from [current] into [next] with the setting at [settingSeconds]
/// (0: off): the setting, but at most a third of either song. Null when off,
/// when [next]'s length is unknown, or when that leaves under a second.
Duration? fadeLength(int settingSeconds, Duration current, Duration? next) {
  if (settingSeconds <= 0 || next == null) return null;
  var ms = settingSeconds * 1000;
  ms = math.min(ms, current.inMilliseconds ~/ 3);
  ms = math.min(ms, next.inMilliseconds ~/ 3);
  if (ms < 1000) return null;
  return Duration(milliseconds: ms);
}

/// The two songs' gains [t] of the way (0 to 1) through a fade: equal-power,
/// so the loudness stays even.
({double outgoing, double incoming}) fadeGains(double t) {
  final x = t.clamp(0.0, 1.0) * math.pi / 2;
  return (outgoing: math.cos(x), incoming: math.sin(x));
}

/// The longest crossfade the setting offers, in seconds.
const int kMaxCrossfadeSeconds = 12;

/// The crossfade setting as stored (seconds as text): 0, off, unless it
/// holds a number of seconds; at most [kMaxCrossfadeSeconds].
int crossfadeSecondsFrom(String? stored) =>
    (int.tryParse(stored ?? '') ?? 0).clamp(0, kMaxCrossfadeSeconds);
