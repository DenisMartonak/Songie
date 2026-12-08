import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/library/art_cache.dart';
import 'package:songies/providers.dart';
import 'package:songies/theme/app_theme.dart';
import 'package:songies/theme/contrast.dart';
import 'package:songies/theme/cover_palette.dart';
import 'package:songies/theme/theme_spec.dart';
import 'package:songies/ui/now_playing/now_playing_page.dart';
import 'package:songies/ui/now_playing/wave_background.dart';

import '../../helpers/ui_harness.dart';

const _red = [
  Color(0xFFB02030),
  Color(0xFF601020),
  Color(0xFFE08040),
  Color(0xFF301018),
  Color(0xFFD04060),
];
const _blue = [
  Color(0xFF2040B0),
  Color(0xFF102060),
  Color(0xFF40A0E0),
  Color(0xFF101830),
  Color(0xFF6040D0),
];

CoverPalette _palette(List<Color> waves) => CoverPalette(
  dominant: waves.first,
  vibrant: waves.first,
  muted: waves.first,
  waves: waves,
);

void main() {
  late UiHarness h;
  late Directory art;
  setUp(() async {
    h = await UiHarness.create();
    art = Directory.systemTemp.createTempSync('waves');
  });
  tearDown(() async {
    await h.dispose();
    art.deleteSync(recursive: true);
  });

  final waves = find.byKey(const Key('nowPlaying.waves'));

  WavePainter painter(WidgetTester tester) =>
      tester
              .widget<CustomPaint>(
                find.descendant(
                  of: waves,
                  matching: find.byWidgetPredicate(
                    (w) => w is CustomPaint && w.painter is WavePainter,
                  ),
                ),
              )
              .painter!
          as WavePainter;

  /// Whether the waves moved over the next second.
  Future<bool> moves(WidgetTester tester) async {
    final before = painter(tester).time.value;
    await tester.pump(const Duration(seconds: 1));
    return painter(tester).time.value != before;
  }

  /// Now Playing with a red and a blue cover queued, and one song without.
  Future<void> pump(
    WidgetTester tester, {
    bool disableAnimations = false,
    bool? moving,
    Size size = const Size(400, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tracks = await real(tester, () async {
      if (moving != null) {
        await SettingsRepository(h.db).setBool(kMovingPlayerBackground, moving);
      }
      for (final (id, art) in [('t1', 'red'), ('t2', 'blue'), ('t3', null)]) {
        await h.addTrack(id, title: 'Song $id');
        if (art != null) {
          await h.db.customStatement(
            "update tracks set artwork_ref = '$art' where id = '$id'",
          );
        }
      }
      final all = await h.db.select(h.db.tracks).get();
      return all..sort((a, b) => a.id.compareTo(b.id));
    });
    final List<Override> overrides = [
      artCacheProvider.overrideWithValue(ArtCache(art)),
      artPaletteProvider.overrideWith((ref, art) async {
        // As long as reading a cover takes.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return switch (art) {
          'red' => _palette(_red),
          'blue' => _palette(_blue),
          _ => null,
        };
      }),
    ];
    await tester.pumpWidget(
      h.app(
        disableAnimations: disableAnimations,
        initialLocation: '/now-playing',
        extraOverrides: overrides,
        routes: [GoRoute(path: '/now-playing', pageBuilder: nowPlayingPage)],
      ),
    );
    await flush(tester);
    await real(tester, () => h.player.playQueue(tracks));
    await flush(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
  }

  for (final size in [const Size(400, 800), const Size(1280, 800)]) {
    uiTest("the cover's colours move while playing, at $size", (tester) async {
      await pump(tester, size: size);
      expect(painter(tester).colors, _red);
      expect(await moves(tester), isTrue);
      // The theme's own colours are nowhere.
      expect(find.byKey(const Key('nowPlaying.glow')), findsNothing);
    });
  }

  uiTest('they move about 2.5 wave-seconds every second', (tester) async {
    await pump(tester);
    final before = painter(tester).time.value;
    await tester.pump(const Duration(seconds: 1));
    expect(painter(tester).time.value - before, closeTo(2.5, 0.1));
  });

  uiTest('paused, they stand still', (tester) async {
    await pump(tester);
    await real(tester, h.player.pause);
    await flush(tester);
    expect(await moves(tester), isFalse);
    expect(painter(tester).colors, _red);
  });

  uiTest('with the setting off they stand still in the same colours', (
    tester,
  ) async {
    await pump(tester, moving: false);
    expect(painter(tester).colors, _red);
    expect(await moves(tester), isFalse);
  });

  uiTest('with motion reduced they stand still', (tester) async {
    await pump(tester, disableAnimations: true);
    expect(painter(tester).colors, _red);
    expect(await moves(tester), isFalse);
  });

  uiTest('off screen they stand still, and go on after', (tester) async {
    await pump(tester);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(await moves(tester), isFalse);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(await moves(tester), isTrue);
  });

  uiTest('the next cover blends in without a flash of the theme', (
    tester,
  ) async {
    await pump(tester);
    await real(tester, h.player.next);
    await flush(tester);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(waves, findsOneWidget);
      expect(find.byKey(const Key('nowPlaying.glow')), findsNothing);
    }
    await tester.pump(const Duration(seconds: 2));
    expect(painter(tester).colors, _blue);
  });

  uiTest("a song without a cover has the theme's background", (tester) async {
    await pump(tester);
    await real(tester, h.player.next);
    await real(tester, h.player.next);
    await flush(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(waves, findsNothing);
    expect(find.byKey(const Key('nowPlaying.glow')), findsOneWidget);
  });

  group('readability', () {
    final light = ThemeSpec.builtInDefault.copyWith(
      background: const Color(0xFFF4F4F4),
      surface: const Color(0xFFFFFFFF),
      text: const Color(0xFF111111),
    );
    const white = [
      Color(0xFFFFFFFF),
      Color(0xFFF0F0F0),
      Color(0xFFFFFF00),
      Color(0xFF00FFFF),
      Color(0xFFE0E0E0),
    ];
    const primaries = [
      Color(0xFFFF0000),
      Color(0xFF00FF00),
      Color(0xFF0000FF),
      Color(0xFF000000),
      Color(0xFFFFFFFF),
    ];
    for (final (name, spec) in [
      ('dark', ThemeSpec.builtInDefault),
      ('album glow', ThemeSpec.albumGlow),
      ('terminal', ThemeSpec.terminal),
      ('light', light),
    ]) {
      test('$name: text and label reach 4.5:1 on any mix of any cover', () {
        final c = SongiesColors.fromSpec(spec);
        for (final cover in [_red, _blue, white, primaries]) {
          final scrim = waveScrim(c, cover);
          for (final x in cover) {
            for (final y in cover) {
              for (final t in [0.0, 0.25, 0.5, 0.75]) {
                final bg = Color.alphaBlend(scrim, Color.lerp(x, y, t)!);
                final label = Color.alphaBlend(c.text.withAlpha(179), bg);
                expect(contrastRatio(c.text, bg), greaterThanOrEqualTo(4.49));
                expect(contrastRatio(label, bg), greaterThanOrEqualTo(4.49));
              }
            }
          }
        }
      });
    }

    test('a dark cover needs less over it than a white one', () {
      final c = SongiesColors.fromSpec(ThemeSpec.builtInDefault);
      const dark = [Color(0xFF101830), Color(0xFF102060)];
      expect(waveScrim(c, dark).a, 0);
      expect(waveScrim(c, white).a, greaterThan(0.3));
    });
  });

  // The real shader: it loads, takes its uniforms and paints moving colours.
  testWidgets('the shader paints the colours and moves', (tester) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset('shaders/waves.frag');
      Future<List<int>> render(double at) async {
        final recorder = ui.PictureRecorder();
        WavePainter(
          time: ValueNotifier(at),
          colors: _red,
          scrim: const Color(0x00000000),
          shader: program.fragmentShader(),
        ).paint(Canvas(recorder), const Size(64, 40));
        final image = await recorder.endRecording().toImage(64, 40);
        final bytes = await image.toByteData();
        return bytes!.buffer.asUint8List();
      }

      final a = await render(20);
      final b = await render(30);
      expect(a, isNot(b));
      // Only the cover's reds: never a blue or green pixel.
      for (var i = 0; i < a.length; i += 4) {
        expect(a[i], greaterThanOrEqualTo(a[i + 2] - 2));
        expect(a[i], greaterThanOrEqualTo(a[i + 1] - 2));
      }
    });
  });
}
