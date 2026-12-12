import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/providers.dart';
import 'package:songies/theme/theme_spec.dart';
import 'package:songies/ui/motion/frame_clock.dart';
import 'package:songies/ui/now_playing/now_playing_page.dart';
import 'package:songies/ui/now_playing/player_snow.dart';

import '../../helpers/ui_harness.dart';

final _light = ThemeSpec.builtInDefault.copyWith(
  background: const Color(0xFFF4F4F4),
  surface: const Color(0xFFFFFFFF),
  text: const Color(0xFF111111),
);

const _phone = Size(400, 800);
const _desktop = Size(1280, 800);

void main() {
  group('season', () {
    test('is December 1 to January 6, every year', () {
      for (final (date, snow) in [
        (DateTime(2026, 11, 30, 23, 59), false),
        (DateTime(2026, 12), true),
        (DateTime(2026, 12, 31, 23, 59), true),
        (DateTime(2027, 1, 6, 23, 59), true),
        (DateTime(2027, 1, 7), false),
        (DateTime(2027, 7, 1), false),
        (DateTime(2030, 12, 24), true),
      ]) {
        expect(isSnowSeason(date), snow, reason: '$date');
      }
    });

    test('is read again each time the player opens', () async {
      var now = DateTime(2026, 11, 30);
      final container = ProviderContainer(
        overrides: [nowProvider.overrideWithValue(() => now)],
      );
      addTearDown(container.dispose);
      final open = container.listen(snowSeasonProvider, (_, _) {});
      expect(open.read(), isFalse);
      open.close();
      await container.pump();
      now = DateTime(2026, 12);
      expect(container.listen(snowSeasonProvider, (_, _) {}).read(), isTrue);
    });
  });

  test('flakes keep their place when the window is resized', () {
    for (var i = 0; i < 60; i++) {
      final a = flakeAt(i, 1234.5, const Size(400, 800));
      final b = flakeAt(i, 1234.5, const Size(404, 808));
      expect((a - b).distance, lessThan(20));
    }
  });

  group('player', () {
    late UiHarness h;
    setUp(
      () async => h = await UiHarness.create()
        ..snowSeason = true,
    );
    tearDown(() => h.dispose());

    final back = find.byKey(const Key('nowPlaying.snow.back'));
    final front = find.byKey(const Key('nowPlaying.snow.front'));

    SnowPainter painter(WidgetTester tester, Finder layer) =>
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: layer,
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as SnowPainter;

    /// How much of the snow is behind and in front of the page.
    (double, double) shares(WidgetTester tester) =>
        (painter(tester, back).share(), painter(tester, front).share());

    Future<bool> falls(WidgetTester tester) async {
      final before = painter(tester, back).time.value;
      await tester.pump(const Duration(seconds: 1));
      return painter(tester, back).time.value > before;
    }

    Future<void> pump(
      WidgetTester tester, {
      Size size = _phone,
      bool? setting,
      bool disableAnimations = false,
      ThemeSpec theme = ThemeSpec.builtInDefault,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (setting != null) {
        await real(
          tester,
          () => SettingsRepository(h.db).setBool(kPlayerSnow, setting),
        );
      }
      await tester.pumpWidget(
        h.app(
          theme: theme,
          disableAnimations: disableAnimations,
          initialLocation: '/now-playing',
          routes: [GoRoute(path: '/now-playing', pageBuilder: nowPlayingPage)],
        ),
      );
      await settle(tester);
    }

    uiTest('phone: in front on Player, behind on Lyrics and Queue', (
      tester,
    ) async {
      await pump(tester);
      expect(shares(tester), (0, 1));
      // Nothing is playing, and it falls all the same.
      expect(h.player.state.playing, isFalse);
      expect(await falls(tester), isTrue);

      final pages = tester.widget<PageView>(
        find.byKey(const Key('nowPlaying.pages')),
      );
      // Halfway through a swipe it is half in front, half behind.
      pages.controller!.jumpTo(200);
      await tester.pump();
      expect(shares(tester), (0.5, 0.5));
      for (final page in [1, 2]) {
        pages.controller!.jumpToPage(page);
        await tester.pump();
        expect(shares(tester), (1, 0), reason: 'tab $page');
      }
    });

    uiTest('phone: falls over the waves while a song plays', (tester) async {
      await real(tester, () => h.addTrack('t1', title: 'Song one'));
      await pump(tester);
      final tracks = await real(tester, () => h.db.select(h.db.tracks).get());
      await real(tester, () => h.player.playQueue(tracks));
      await settle(tester);
      expect(h.player.state.playing, isTrue);
      expect(shares(tester), (0, 1));
      expect(await falls(tester), isTrue);
    });

    uiTest('desktop: always behind', (tester) async {
      await pump(tester, size: _desktop);
      expect(shares(tester), (1, 0));
      expect(await falls(tester), isTrue);
    });

    uiTest('both layers show the same flakes', (tester) async {
      await pump(tester);
      expect(painter(tester, back).time, same(painter(tester, front).time));
    });

    uiTest('taps and swipes reach the page under it', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Lyrics'));
      await settle(tester);
      expect(shares(tester), (1, 0));
      await tester.fling(
        find.byKey(const Key('nowPlaying.pages')),
        const Offset(300, 0),
        1000,
      );
      await settle(tester);
      expect(shares(tester), (0, 1));
    });

    for (final (name, season, setting, still) in [
      ('out of season', false, true, false),
      ('turned off', true, false, false),
      ('with reduced motion', true, true, true),
    ]) {
      uiTest('no snow $name', (tester) async {
        h.snowSeason = season;
        await pump(tester, setting: setting, disableAnimations: still);
        expect(find.byType(NowPlayingPage), findsOneWidget);
        expect(back, findsNothing);
        expect(front, findsNothing);
        expect(decorationClock.running, isFalse);
      });
    }

    uiTest('turning it off keeps the tab that is open', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Lyrics'));
      await settle(tester);
      final pages = tester.state(find.byKey(const Key('nowPlaying.pages')));
      await real(
        tester,
        () => SettingsRepository(h.db).setBool(kPlayerSnow, false),
      );
      await settle(tester);
      expect(back, findsNothing);
      expect(
        tester.state(find.byKey(const Key('nowPlaying.pages'))),
        same(pages),
      );
    });

    uiTest('holds still while the app is hidden or the player closed', (
      tester,
    ) async {
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      await pump(tester);
      expect(decorationClock.running, isTrue);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(decorationClock.running, isFalse);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(decorationClock.running, isTrue);

      await tester.pumpWidget(const SizedBox());
      expect(decorationClock.running, isFalse);
    });

    uiTest('white on a dark theme, not on a light one', (tester) async {
      await pump(tester);
      expect(painter(tester, back).color, Colors.white);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, theme: _light);
      await tester.pump(const Duration(seconds: 1));
      expect(painter(tester, back).color, isNot(Colors.white));
    });
  });
}
