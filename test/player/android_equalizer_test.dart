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
