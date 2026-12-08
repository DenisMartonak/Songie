import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/player/eq_presets.dart';
import 'package:songies/player/equalizer.dart';
import 'package:songies/providers.dart';
import 'package:songies/ui/equalizer/equalizer_panel.dart';
import 'package:songies/ui/settings/playback_settings.dart';

import '../../helpers/ui_harness.dart';

class FakeEqualizer implements Equalizer {
  final applied = <EqSettings>[];

  @override
  bool get available => true;

  @override
  Future<void> apply(EqSettings settings) async => applied.add(settings);
}

void main() {
  late UiHarness h;
  late FakeEqualizer eq;
  setUp(() async {
    h = await UiHarness.create();
    eq = FakeEqualizer();
  });
  tearDown(() => h.dispose());

  final row = find.byKey(const Key('settings.equalizer'));
  Finder key(String k) => find.byKey(Key(k));

  Future<void> store(WidgetTester tester, String k, String? v) =>
      real(tester, () => SettingsRepository(h.db).setString(k, v));
  Future<String?> stored(WidgetTester tester, String k) =>
      real(tester, () => SettingsRepository(h.db).getString(k));

  Future<void> pump(
    WidgetTester tester, {
    bool open = true,
    Size size = const Size(400, 800),
    double textScale = 1,
    List<Override> extra = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      h.app(
        initialLocation: '/settings',
        extraOverrides: [equalizerProvider.overrideWithValue(eq), ...extra],
        routes: [
          GoRoute(
            path: '/settings',
            builder: (_, _) => Scaffold(
              body: ListView(children: const [PlaybackSettingsSection()]),
            ),
          ),
        ],
      ),
    );
    await settle(tester);
    if (!open) return;
    await tester.tap(row);
    await settle(tester);
  }

  Finder inRow(String text) =>
      find.descendant(of: row, matching: find.text(text));
  String name(WidgetTester tester) => tester.widget<Text>(key('eq.name')).data!;
  Slider band(WidgetTester tester, int i) => tester.widget(key('eq.band.$i'));

  /// Drags band [i] by [dy] (up is negative).
  Future<void> drag(WidgetTester tester, int i, double dy) async {
    final g = await tester.startGesture(tester.getCenter(key('eq.band.$i')));
    for (var n = 0; n < 10; n++) {
      await g.moveBy(Offset(0, dy / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await settle(tester);
  }

  group('crossfade (SON-12)', () {
    final toggle = find.byKey(const Key('settings.crossfade'));
    final slider = find.byKey(const Key('settings.crossfade.seconds'));

    uiTest('off by default, with no slider', (tester) async {
      await pump(tester, open: false);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(slider, findsNothing);
    });

    uiTest('turning it on fades 5 s; the slider sets 1 to 12 s', (
      tester,
    ) async {
      await pump(tester, open: false);
      await tester.tap(toggle);
      await settle(tester);
      expect(await stored(tester, kCrossfadeSeconds), '5');
      final s = tester.widget<Slider>(slider);
      expect((s.min, s.max, s.value), (1.0, 12.0, 5.0));
      expect(find.text('5 s'), findsOneWidget);
      s.onChanged!(8);
      await settle(tester);
      expect(await stored(tester, kCrossfadeSeconds), '8');
      expect(find.text('8 s'), findsOneWidget);
      await tester.tap(toggle);
      await settle(tester);
      expect(await stored(tester, kCrossfadeSeconds), '0');
      expect(slider, findsNothing);
    });
  });

  uiTest('the row says Off, the preset, or Custom; and the speed', (
    tester,
  ) async {
    await pump(tester, open: false);
    expect(inRow('Off'), findsOneWidget);
    // As builds before SON-8 stored it.
    await store(tester, kEqPreset, 'rock');
    await store(tester, kEqSettings, null);
    await pump(tester, open: false);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, open: false);
    expect(inRow('Rock'), findsOneWidget);
    await real(tester, () => h.player.setSpeed(1.25));
    await settle(tester);
    expect(inRow('Rock · 1.25×'), findsOneWidget);
  });

  uiTest('a preset sets the bands, switches on, is stored and applied', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(key('eq.tab.genres'));
    await settle(tester);
    await tester.tap(key('eq.preset.rock'));
    await settle(tester);
    final rock = EqSettings(on: true, gains: EqPreset.rock.gains);
    expect(eq.applied.last, rock);
    expect(eqSettingsFrom(current: await stored(tester, kEqSettings)), rock);
    expect(name(tester), 'Rock');
    expect(band(tester, 0).value, 4);
    expect(tester.widget<Text>(key('eq.db.0')).data, '+4');
    expect(tester.widget<Text>(key('eq.db.4')).data, '−1');
    expect(tester.widget<Switch>(key('eq.switch')).value, isTrue);

    await tester.tap(key('eq.switch'));
    await settle(tester);
    expect(eq.applied.last.effective, kEqFlat);
    // The bands are kept for the next time.
    expect(band(tester, 0).value, 4);
  });

  uiTest('dragging a band in the sheet moves it, is heard at once and stored '
      'when let go', (tester) async {
    await pump(tester);
    final sheet = tester.getRect(key('eq.sheet'));
    await drag(tester, 5, -50);
    expect(tester.getRect(key('eq.sheet')), sheet, reason: 'the sheet stays');
    final db = band(tester, 5).value;
    expect(db, greaterThan(3));
    expect(db, db.roundToDouble());
    expect(eq.applied.last.gains[5], db);
    expect(eq.applied.last.on, isTrue);
    expect(eq.applied.length, greaterThan(2), reason: 'while dragging');
    expect(
      eqSettingsFrom(current: await stored(tester, kEqSettings)).gains[5],
      db,
    );
    expect(name(tester), 'Custom');

    await tester.tap(key('eq.reset'));
    await settle(tester);
    expect(eq.applied.last.gains, kEqFlat);
    expect(name(tester), 'Flat');
  });

  uiTest('saving, picking and deleting a preset of my own', (tester) async {
    await pump(tester);
    await tester.tap(key('eq.tab.mine'));
    await settle(tester);
    expect(find.textContaining('keep your own preset'), findsOneWidget);
    await drag(tester, 0, -40);
    final gains = eq.applied.last.gains;
    await tester.tap(key('eq.save'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Car');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);
    expect(name(tester), 'Car');
    expect(key('eq.mine.Car'), findsOneWidget);
    expect(
      decodeMyEqPresets(await stored(tester, kMyEqPresets)).single.gains,
      gains,
    );

    await tester.tap(key('eq.reset'));
    await settle(tester);
    await tester.tap(key('eq.mine.Car'));
    await settle(tester);
    expect(eq.applied.last.gains, gains);

    await tester.tap(find.byTooltip('Delete Car'));
    await settle(tester);
    expect(key('eq.mine.Car'), findsNothing);
    expect(await stored(tester, kMyEqPresets), isNull);
    // The sound stays as it is.
    expect(band(tester, 0).value, gains[0]);
  });

  uiTest('the speed slider sets the speed in steps; its value resets it', (
    tester,
  ) async {
    await pump(tester);
    final rect = tester.getRect(key('eq.speed'));
    await tester.tapAt(Offset(rect.center.dx, rect.center.dy));
    await settle(tester);
    final speed = h.player.state.speed;
    expect(speed, closeTo(1.25, 0.06));
    expect((speed * 20).roundToDouble(), closeTo(speed * 20, 1e-6));
    await tester.tap(key('eq.speed.reset'));
    await settle(tester);
    expect(h.player.state.speed, 1);
  });

  test('a band fills from 0 dB to the thumb, either way', () {
    const track = Rect.fromLTWH(10, 0, 100, 4);
    expect(
      CenteredTrackShape.fill(track, 85),
      const Rect.fromLTRB(60, 0, 85, 4),
    );
    expect(
      CenteredTrackShape.fill(track, 20),
      const Rect.fromLTRB(20, 0, 60, 4),
    );
    expect(CenteredTrackShape.fill(track, 60).width, 0);
  });

  uiTest('no speed in a room', (tester) async {
    await pump(tester, extra: [inRoomProvider.overrideWithValue(true)]);
    expect(key('eq.speed'), findsNothing);
    expect(key('eq.band.0'), findsOneWidget);
  });

  for (final (size, scale) in [
    (const Size(320, 640), 1.0),
    (const Size(360, 640), 1.3),
  ]) {
    uiTest('fits ${size.width.toInt()} px at ${scale}x text', (tester) async {
      await store(
        tester,
        kMyEqPresets,
        encodeMyEqPresets([
          (name: 'A very long preset name', gains: EqPreset.jazz.gains),
        ]),
      );
      await pump(tester, size: size, textScale: scale);
      for (final tab in ['enhance', 'genres', 'accents', 'mine']) {
        await tester.tap(key('eq.tab.$tab'));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: tab);
      }
    });
  }

  uiTest('desktop: a card', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await pump(tester, size: const Size(1000, 700));
      expect(key('eq.card'), findsOneWidget);
      expect(key('eq.sheet'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
