import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// The bands (Hz) every preset's gains are given for.
const kEqBandsHz = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// How far a band goes either way (dB), in steps of 1.
const double kEqMaxDb = 12;

/// No change in any band.
const List<double> kEqFlat = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

/// The groups the ready-made presets come in (SON-8).
enum EqGroup {
  enhance('Enhance'),
  genres('Genres'),
  accents('Accents');

  const EqGroup(this.label);

  final String label;

  List<EqPreset> get presets => [
    for (final p in EqPreset.values)
      if (p.group == this) p,
  ];
}

/// The ready-made equalizer presets, in the order their group lists them.
enum EqPreset {
  hiFi('Hi-Fi', EqGroup.enhance, [3, 2, 1, 0, 0, 0, 1, 2, 3, 4]),
  clarity('Clarity', EqGroup.enhance, [-1, -1, -1, -1, 0, 1, 3, 4, 3, 2]),
  warmth('Warmth', EqGroup.enhance, [2, 3, 3, 2, 1, 0, -1, -1, -2, -2]),
  spacious('Spacious', EqGroup.enhance, [3, 2, 0, -2, -2, -1, 1, 3, 4, 4]),
  headphones('Headphones', EqGroup.enhance, [3, 4, 2, 0, -1, 0, 1, 2, 1, 2]),
  laptop('Laptop', EqGroup.enhance, [-6, -3, 3, 4, 3, 1, 1, 2, 2, 1]),
  night('Night', EqGroup.enhance, [-5, -3, -1, 1, 2, 2, 1, 0, -2, -3]),
  punch('Punch', EqGroup.enhance, [4, 5, 3, 0, -1, 1, 2, 3, 2, 1]),
  smooth('Smooth', EqGroup.enhance, [1, 1, 1, 1, 0, 0, -1, -2, -2, -2]),

  rock('Rock', EqGroup.genres, [4, 3, 2, 0, -1, 0, 2, 3, 4, 4]),
  pop('Pop', EqGroup.genres, [-1, 0, 2, 3, 3, 2, 0, -1, -1, -1]),
  hipHop('Hip-hop', EqGroup.genres, [5, 5, 3, 1, -1, -1, 1, 0, 1, 2]),
  electronic('Electronic', EqGroup.genres, [5, 4, 1, 0, -2, 1, 0, 2, 4, 5]),
  rnb('R&B', EqGroup.genres, [3, 6, 5, 1, -2, -1, 1, 2, 2, 3]),
  metal('Metal', EqGroup.genres, [4, 3, 1, 0, -1, 0, 2, 4, 4, 3]),
  jazz('Jazz', EqGroup.genres, [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
  classical('Classical', EqGroup.genres, [0, 0, 0, 0, 0, 0, -2, -2, -2, -3]),
  acoustic('Acoustic', EqGroup.genres, [3, 3, 2, 1, 1, 1, 2, 2, 2, 1]),

  bassBoost('Bass boost', EqGroup.accents, [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
  bassCut('Bass cut', EqGroup.accents, [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
  vocal('Vocal', EqGroup.accents, [-2, -2, -1, 1, 3, 3, 2, 1, 0, -1]),
  trebleBoost('Treble boost', EqGroup.accents, [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
  trebleCut('Treble cut', EqGroup.accents, [0, 0, 0, 0, 0, -1, -2, -4, -5, -6]),
  loudness('Loudness', EqGroup.accents, [5, 3, 0, 0, -1, 0, 0, 0, 3, 4]);

  const EqPreset(this.label, this.group, this.gains);

  final String label;
  final EqGroup group;

  /// Gain (dB) per band of [kEqBandsHz].
  final List<double> gains;
}

/// The equalizer as the user set it on this device: its switch and the gain
/// of every band. Switched off, the bands are kept.
@immutable
class EqSettings {
  const EqSettings({this.on = false, this.gains = kEqFlat});

  static const EqSettings off = EqSettings();

  final bool on;

  /// Gain (dB) per band of [kEqBandsHz].
  final List<double> gains;

  /// What the sound gets.
  List<double> get effective => on ? gains : kEqFlat;

  EqSettings copyWith({bool? on, List<double>? gains}) =>
      EqSettings(on: on ?? this.on, gains: gains ?? this.gains);

  /// The ready-made preset the bands are set to, if any.
  EqPreset? get preset =>
      EqPreset.values.where((p) => listEquals(p.gains, gains)).firstOrNull;

  String toJson() => jsonEncode({'on': on, 'gains': gains});

  /// Null for anything that isn't stored settings.
  static EqSettings? fromJson(String? s) {
    if (s == null) return null;
    try {
      final j = jsonDecode(s);
      if (j is! Map) return null;
      final gains = _gains(j['gains']);
      return gains == null
          ? null
          : EqSettings(on: j['on'] == true, gains: gains);
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is EqSettings && other.on == on && listEquals(other.gains, gains);

  @override
  int get hashCode => Object.hash(on, Object.hashAll(gains));
}

List<double>? _gains(Object? o) {
  if (o is! List || o.length != kEqBandsHz.length) return null;
  final out = <double>[];
  for (final g in o) {
    if (g is! num || !g.isFinite) return null;
    out.add(g.toDouble().clamp(-kEqMaxDb, kEqMaxDb));
  }
  return List.unmodifiable(out);
}

/// The stored settings: [current], else what builds before SON-8 stored
/// ([old], a preset's name or "off").
EqSettings eqSettingsFrom({String? current, String? old}) {
  if (EqSettings.fromJson(current) case final s?) return s;
  final p = EqPreset.values.where((p) => p.name == old).firstOrNull;
  return p == null ? EqSettings.off : EqSettings(on: true, gains: p.gains);
}

/// A preset the user saved.
typedef MyEqPreset = ({String name, List<double> gains});

String encodeMyEqPresets(List<MyEqPreset> presets) => jsonEncode([
  for (final p in presets) {'name': p.name, 'gains': p.gains},
]);

/// The saved presets; entries that make no sense are left out.
List<MyEqPreset> decodeMyEqPresets(String? s) {
  if (s == null) return const [];
  try {
    final j = jsonDecode(s);
    if (j is! List) return const [];
    return [
      for (final e in j)
        if (e is Map)
          if ((e['name'], _gains(e['gains'])) case (
            final String name,
            final List<double> gains,
          ))
            (name: name, gains: gains),
    ];
  } on FormatException {
    return const [];
  }
}

/// A level cut (dB) that keeps boosts from clipping: half the biggest boost
/// up to 6 dB, and all of it beyond; 0 when nothing is boosted.
double eqPreampDb(List<double> gains) {
  final top = gains.fold<double>(0, math.max);
  if (top <= 0) return 0;
  return -(top / 2 + math.max(0, top - 6) / 2);
}

/// [gains] for a device's own bands: each takes the gain of the nearest
/// reference band (by octaves), clamped to [minDb]..[maxDb].
List<double> mapGains(
  List<double> gains,
  List<double> bandCentersHz, {
  required double minDb,
  required double maxDb,
}) => [
  for (final hz in bandCentersHz) gains[_nearestBand(hz)].clamp(minDb, maxDb),
];

int _nearestBand(double hz) {
  var best = 0;
  var bestDistance = double.infinity;
  for (var i = 0; i < kEqBandsHz.length; i++) {
    final d = (math.log(hz / kEqBandsHz[i]) / math.ln2).abs();
    if (d < bestDistance) {
      bestDistance = d;
      best = i;
    }
  }
  return best;
}
