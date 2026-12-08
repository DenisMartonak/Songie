import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:songies/player/eq_presets.dart';
import 'package:songies/player/equalizer.dart';

class FakePort implements AndroidEqualizerPort {
  bool? enabled;
  final gains = <int, double>{};

  @override
  Future<({List<double> centersHz, double minDb, double maxDb})>
  bands() async => (
    centersHz: [60.0, 230.0, 910.0, 3600.0, 14000.0],
    minDb: -15.0,
    maxDb: 15.0,
  );

  @override
  Future<void> setEnabled(bool on) async => enabled = on;

  @override
  Future<void> setBandGain(int i, double db) async => gains[i] = db;
}

void main() {
  group('fan-out', fanOutTests);

  test('a preset enables the system equalizer with mapped gains', () async {
    final port = FakePort();
    final eq = AndroidEqualizerControl(port);
    await eq.apply(EqSettings(on: true, gains: EqPreset.bassBoost.gains));
    await pumpEventQueue(); // the band gains follow in the background
    expect(port.enabled, isTrue);
    // mapGains [5, 2, 0, 0, 0] plus the preamp (-3 dB) folded in.
    expect(port.gains, {0: 2.0, 1: -1.0, 2: -3.0, 3: -3.0, 4: -3.0});
    expect(eq.available, isTrue);
  });

  test(
    'apply never waits for the bands (ready only once a song loads)',
    () async {
      final port = SlowPort();
      await AndroidEqualizerControl(port)
          .apply(EqSettings(on: true, gains: EqPreset.rock.gains))
          .timeout(const Duration(seconds: 1));
      expect(port.enabled, isTrue);
    },
  );

  test('Off disables it', () async {
    final port = FakePort();
    final eq = AndroidEqualizerControl(port);
    await eq.apply(EqSettings(on: true, gains: EqPreset.rock.gains));
    await eq.apply(EqSettings.off);
    expect(port.enabled, isFalse);
  });

  test('a newer change wins over one still waiting for the bands', () async {
    final port = GatedPort();
    final eq = AndroidEqualizerControl(port);
    await eq.apply(EqSettings(on: true, gains: EqPreset.rock.gains));
    await eq.apply(EqSettings(on: true, gains: EqPreset.bassBoost.gains));
    port.gate.complete();
    await pumpEventQueue();
    expect(port.gains, {0: 2.0, 1: -1.0, 2: -3.0, 3: -3.0, 4: -3.0});
    expect(port.sets, 5);
  });
}

class GatedPort extends FakePort {
  final gate = Completer<void>();
  int sets = 0;

  @override
  Future<({List<double> centersHz, double minDb, double maxDb})> bands() async {
    await gate.future;
    return super.bands();
  }

  @override
  Future<void> setBandGain(int i, double db) {
    sets++;
    return super.setBandGain(i, db);
  }
}

class SlowPort extends FakePort {
  @override
  Future<({List<double> centersHz, double minDb, double maxDb})> bands() =>
      Completer<({List<double> centersHz, double minDb, double maxDb})>()
          .future;
}

/// A port whose effect never answers (its player hasn't loaded yet).
class StuckPort extends FakePort {
  @override
  Future<void> setEnabled(bool on) => Completer<void>().future;

  @override
  Future<void> setBandGain(int i, double db) => Completer<void>().future;
}

// SON-12: with crossfade there are two players, each with its own effect.
void fanOutTests() {
  test(
    'every change reaches every player, waiting only on the first',
    () async {
      final a = FakePort();
      final b = StuckPort();
      final fan = FanOutEqualizerPort(a)..add(b);
      await AndroidEqualizerControl(fan)
          .apply(EqSettings(on: true, gains: EqPreset.bassBoost.gains))
          .timeout(const Duration(seconds: 1));
      await pumpEventQueue();
      expect(a.enabled, isTrue);
      expect(a.gains, hasLength(5));
    },
  );

  test('a player added later gets the last settings', () async {
    final a = FakePort();
    final fan = FanOutEqualizerPort(a);
    final eq = AndroidEqualizerControl(fan);
    await eq.apply(EqSettings(on: true, gains: EqPreset.bassBoost.gains));
    await pumpEventQueue();
    final b = FakePort();
    fan.add(b);
    await pumpEventQueue();
    expect(b.enabled, isTrue);
    expect(b.gains, a.gains);
  });

  test('a removed player gets nothing more; the next one leads', () async {
    final a = FakePort();
    final b = FakePort();
    final fan = FanOutEqualizerPort(a)..add(b);
    fan.remove(a);
    await fan.setEnabled(false);
    expect(a.enabled, isNull);
    expect(b.enabled, isFalse);
    expect((await fan.bands()).centersHz, hasLength(5));
  });
}
