import 'dart:async';

import 'package:just_audio/just_audio.dart' show AndroidEqualizer;
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';

import '../core/log.dart';
import 'eq_presets.dart';

/// Shapes the sound, on whichever engine plays it.
abstract class Equalizer {
  /// Whether this platform has an equalizer.
  bool get available;

  /// Applies [settings] now and to every player made later.
  Future<void> apply(EqSettings settings);
}

/// mpv as [MpvEqualizerControl] uses it; faked in tests.
abstract class MpvCommands {
  Iterable<Object> get players;
  set onPlayerCreated(void Function(Object player)? f);
  Future<void> setFilter(Object player, String af);
  Future<void> command(Object player, List<String> args);
}

const _label = 'songieseq';

/// mpv's audio filter for [gains]: one octave-wide peaking equalizer per band
/// of [kEqBandsHz] and a last one for the preamp, so wide (30 octaves) that it
/// is the same gain at every frequency. Each is named so a gain can also be
/// changed in the playing chain. mpv rebuilds the chain from this option for
/// every file, so the option itself carries the gains.
///
/// Windows' libmpv (media_kit's audio build) has no other FFmpeg filter than
/// `equalizer`: neither `volume` (with it no song plays at all) nor
/// `aresample`, so mpv's own `format` converts the samples first (FLAC and
/// WAV need it). Checked by playing files through that DLL (SON-8).
String mpvEqFilter(List<double> gains) {
  final stages = [
    for (var i = 0; i < kEqBandsHz.length; i++)
      'equalizer@b$i=f=${kEqBandsHz[i]}:t=o:w=1:'
          'g=${gains[i].toStringAsFixed(1)}',
    'equalizer@pre=f=1000:t=o:w=30:g=${eqPreampDb(gains).toStringAsFixed(1)}',
  ];
  return 'format=format=floatp,@$_label:lavfi=[${stages.join(',')}]';
}

/// The desktop equalizer. Every mpv player's `af` option holds the current
/// gains (so the next file and a rebuilt player get them, and mpv swaps the
/// playing chain without a gap); with [liveCommands] a change while a song
/// plays is first sent to the playing chain with `af-command`s, which Windows'
/// older mpv doesn't take for one named stage. Off is every gain at 0 dB.
class MpvEqualizerControl implements Equalizer {
  MpvEqualizerControl({required this._mpv, this.liveCommands = true}) {
    _mpv.onPlayerCreated = (p) => unawaited(_setFilter(p));
  }

  final MpvCommands _mpv;
  final bool liveCommands;
  List<double> _gains = kEqFlat;

  @override
  bool get available => true;

  @override
  Future<void> apply(EqSettings settings) async {
    _gains = settings.effective;
    for (final p in _mpv.players.toList()) {
      if (liveCommands) await _sendToPlaying(p, _gains);
      await _setFilter(p);
    }
  }

  Future<void> _setFilter(Object player) async {
    try {
      await _mpv.setFilter(player, mpvEqFilter(_gains));
    } catch (e) {
      AppLog.w('Equalizer: could not set the filter ($e)');
    }
  }

  Future<void> _sendToPlaying(Object player, List<double> gains) async {
    Future<void> gain(String stage, double db) => _mpv.command(player, [
      'af-command',
      _label,
      'g',
      db.toStringAsFixed(1),
      'equalizer@$stage',
    ]);
    try {
      for (var i = 0; i < kEqBandsHz.length; i++) {
        await gain('b$i', gains[i]);
      }
      await gain('pre', eqPreampDb(gains));
    } catch (e) {
      AppLog.w('Equalizer: mpv refused a gain change ($e)');
    }
  }
}

/// [MpvCommands] over the patched `just_audio_media_kit` (PATCHED.md).
class MediaKitMpvCommands implements MpvCommands {
  @override
  Iterable<Object> get players => JustAudioMediaKit.livePlayers;

  @override
  set onPlayerCreated(void Function(Object player)? f) =>
      JustAudioMediaKit.onPlayerCreated = f;

  @override
  Future<void> setFilter(Object player, String af) =>
      ((player as Player).platform! as NativePlayer).setProperty('af', af);

  @override
  Future<void> command(Object player, List<String> args) =>
      ((player as Player).platform! as NativePlayer).command(args);
}

/// The phone's equalizer as [AndroidEqualizerControl] uses it; faked in
/// tests.
abstract class AndroidEqualizerPort {
  Future<({List<double> centersHz, double minDb, double maxDb})> bands();
  Future<void> setEnabled(bool on);
  Future<void> setBandGain(int i, double db);
}

/// The Android equalizer: the system's own bands, each given the nearest
/// band's gain with the preamp folded in. Off disables the effect.
class AndroidEqualizerControl implements Equalizer {
  AndroidEqualizerControl(this._port);

  final AndroidEqualizerPort _port;
  int _applied = 0;

  @override
  bool get available => true;

  @override
  Future<void> apply(EqSettings settings) async {
    final latest = ++_applied;
    try {
      // Recorded at once and sent when the player starts; the bands are only
      // known once a song has loaded, so their gains follow in the
      // background (just_audio replays them whenever the player restarts).
      await _port.setEnabled(settings.on);
    } catch (e) {
      AppLog.w('Equalizer: the system equalizer refused a change ($e)');
    }
    if (settings.on) unawaited(_setGains(settings.gains, latest));
  }

  Future<void> _setGains(List<double> wanted, int latest) async {
    try {
      final b = await _port.bands();
      final pre = eqPreampDb(wanted);
      final gains = mapGains(
        wanted,
        b.centersHz,
        minDb: b.minDb - pre,
        maxDb: b.maxDb - pre,
      );
      for (var i = 0; i < gains.length; i++) {
        // A newer change (a band being dragged) sets its own.
        if (latest != _applied) return;
        await _port.setBandGain(i, (gains[i] + pre).clamp(b.minDb, b.maxDb));
      }
    } catch (e) {
      AppLog.w('Equalizer: the system equalizer refused a change ($e)');
    }
  }
}

/// One equalizer over the effects of several players (crossfade's two,
/// SON-12). Changes are awaited on the oldest only and sent to the others in
/// the background: an effect's bands are known only once its player has
/// loaded. A player added later gets the last settings.
class FanOutEqualizerPort implements AndroidEqualizerPort {
  FanOutEqualizerPort(AndroidEqualizerPort first) : _ports = [first];

  final List<AndroidEqualizerPort> _ports;
  bool? _enabled;
  final Map<int, double> _gains = {};

  void add(AndroidEqualizerPort port) {
    _ports.add(port);
    if (_enabled case final on?) _background(port.setEnabled(on));
    for (final MapEntry(:key, :value) in _gains.entries) {
      _background(port.setBandGain(key, value));
    }
  }

  void remove(AndroidEqualizerPort port) {
    if (_ports.length > 1) _ports.remove(port);
  }

  @override
  Future<({List<double> centersHz, double minDb, double maxDb})> bands() =>
      _ports.first.bands();

  @override
  Future<void> setEnabled(bool on) async {
    _enabled = on;
    for (final p in _ports.skip(1)) {
      _background(p.setEnabled(on));
    }
    await _ports.first.setEnabled(on);
  }

  @override
  Future<void> setBandGain(int i, double db) async {
    _gains[i] = db;
    for (final p in _ports.skip(1)) {
      _background(p.setBandGain(i, db));
    }
    await _ports.first.setBandGain(i, db);
  }

  void _background(Future<void> f) => f.catchError((Object e) {
    AppLog.w('Equalizer: a second player refused a change ($e)');
  });
}

/// [AndroidEqualizerPort] over just_audio's [AndroidEqualizer].
class JustAudioEqualizerPort implements AndroidEqualizerPort {
  JustAudioEqualizerPort(this.effect);

  final AndroidEqualizer effect;

  @override
  Future<({List<double> centersHz, double minDb, double maxDb})> bands() async {
    final p = await effect.parameters;
    return (
      centersHz: [for (final b in p.bands) b.centerFrequency],
      minDb: p.minDecibels,
      maxDb: p.maxDecibels,
    );
  }

  @override
  Future<void> setEnabled(bool on) => effect.setEnabled(on);

  @override
  Future<void> setBandGain(int i, double db) async =>
      (await effect.parameters).bands[i].setGain(db);
}

/// No equalizer (tests, and platforms without one).
class NoEqualizer implements Equalizer {
  const NoEqualizer();

  @override
  bool get available => false;

  @override
  Future<void> apply(EqSettings settings) async {}
}

/// The equalizer for this platform: Android's system effect ([androidEq],
/// which must be in the player's pipeline), or mpv's filter on desktop.
Equalizer equalizerFor({
  required bool android,
  required bool windows,
  AndroidEqualizerPort? androidPort,
  required MpvCommands Function() mpv,
}) {
  if (android && androidPort != null) {
    return AndroidEqualizerControl(androidPort);
  }
  return MpvEqualizerControl(mpv: mpv(), liveCommands: !windows);
}
