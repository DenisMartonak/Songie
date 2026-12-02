import 'package:flutter_test/flutter_test.dart';
import 'package:songies/player/eq_presets.dart';

void main() {
  test('every preset has its own ten gains, in whole steps and in range', () {
    expect(kEqBandsHz, [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]);
    for (final p in EqPreset.values) {
      expect(p.gains, hasLength(10), reason: p.name);
      for (final g in p.gains) {
        expect(g, g.roundToDouble(), reason: p.name);
        expect(g.abs(), lessThanOrEqualTo(kEqMaxDb), reason: p.name);
      }
      // Found again by its gains alone.
      expect(EqSettings(gains: p.gains).preset, p);
    }
    expect(const EqSettings().preset, isNull);
  });

  test('the groups', () {
    expect(EqGroup.enhance.presets.map((p) => p.label), [
      'Hi-Fi',
      'Clarity',
      'Warmth',
      'Spacious',
      'Headphones',
      'Laptop',
      'Night',
      'Punch',
      'Smooth',
    ]);
    expect(
      EqGroup.values.expand((g) => g.presets),
      unorderedEquals(EqPreset.values),
    );
  });

  test('gains map to the nearest band, clamped to the device range', () {
    final bass = EqPreset.bassBoost.gains;
    expect(mapGains(bass, [60, 230, 910, 3600, 14000], minDb: -15, maxDb: 15), [
      5,
      2,
      0,
      0,
      0,
    ]);
    expect(mapGains(bass, [31, 16000], minDb: -3, maxDb: 3), [3, 0]);
  });

  test('preamp: half the biggest boost up to 6 dB, all of it beyond', () {
    double pre(double top) => eqPreampDb([top, ...kEqFlat.skip(1)]);
    expect(pre(6), -3);
    expect(pre(8), -5);
    expect(pre(12), -9);
    expect(pre(0), 0);
    expect(pre(-6), 0);
  });

  test('settings are stored and read back; off keeps the bands', () {
    final s = EqSettings(on: false, gains: EqPreset.rock.gains);
    expect(eqSettingsFrom(current: s.toJson()), s);
    expect(s.effective, kEqFlat);
    expect(s.copyWith(on: true).effective, EqPreset.rock.gains);
  });

  test("an older build's preset name carries over; nonsense is off", () {
    expect(
      eqSettingsFrom(old: 'vocal'),
      EqSettings(on: true, gains: EqPreset.vocal.gains),
    );
    for (final old in [null, 'off', 'nope']) {
      expect(eqSettingsFrom(old: old), EqSettings.off, reason: '$old');
    }
    // What was stored since wins.
    expect(
      eqSettingsFrom(current: EqSettings.off.toJson(), old: 'rock'),
      EqSettings.off,
    );
    for (final bad in ['', '[]', '{"on":true}', '{"on":true,"gains":[1]}']) {
      expect(eqSettingsFrom(current: bad), EqSettings.off, reason: bad);
    }
    expect(
      eqSettingsFrom(current: '{"on":true,"gains":[99,0,0,0,0,0,0,0,0,-99]}')
          .gains,
      [12, 0, 0, 0, 0, 0, 0, 0, 0, -12],
    );
  });

  test('my presets are stored and read back; bad entries are left out', () {
    final mine = [(name: 'Car', gains: EqPreset.punch.gains)];
    final back = decodeMyEqPresets(encodeMyEqPresets(mine));
    expect(back.single.name, 'Car');
    expect(back.single.gains, EqPreset.punch.gains);
    expect(decodeMyEqPresets(null), isEmpty);
    expect(decodeMyEqPresets('nope'), isEmpty);
    expect(decodeMyEqPresets('[{"name":"x","gains":[1]},3]'), isEmpty);
  });
}
