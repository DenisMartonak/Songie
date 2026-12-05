import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/providers.dart';
import 'package:songies/router.dart';
import 'package:songies/theme/app_theme.dart';
import 'package:songies/theme/theme_spec.dart';
import 'package:songies/ui/island/island_host.dart';
import 'package:songies/ui/mini_player/mini_player_host.dart';
import 'package:songies/ui/mini_player/mini_player_mode.dart';
import 'package:songies/ui/mini_player/mini_player_view.dart';
import 'package:songies/ui/shell/desktop_shell.dart';
import 'package:songies/ui/shell/sidebar.dart';

import '../../helpers/fake_lyrics_service.dart';
import '../../helpers/fake_mini_window.dart';
import '../../helpers/ui_harness.dart';

void main() {
  late UiHarness h;
  setUp(() async => h = await UiHarness.create());
  tearDown(() => h.dispose());

  late FakeMiniWindow window;
  late GoRouter router;
  final mini = find.byType(MiniPlayerView);
  final button = find.byKey(const Key('playerBar.miniPlayer'));

  Future<void> pump(
    WidgetTester tester, {
    bool desktop = true,
    bool playing = true,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    window = FakeMiniWindow(tester);
    // Before the app watches the database: a write would then wait for the
    // test's clock.
    final tracks = await real(tester, () async {
      await h.addTrack('t1', title: 'Song one');
      return h.db.select(h.db.tracks).get();
    });
    final popups = PopupTracker();
    router = buildRouter(observers: [popups]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...h.overrides,
          lyricsServiceProvider.overrideWithValue(FakeLyricsService()),
          miniWindowProvider.overrideWithValue(window),
          windowControlsProvider.overrideWithValue(FakeWindowControls()),
          hasCustomTitleBarProvider.overrideWithValue(desktop),
        ],
        child: MaterialApp.router(
          theme: buildThemeData(ThemeSpec.builtInDefault),
          routerConfig: router,
          builder: (_, c) => MiniPlayerHost(
            popups: popups,
            navigation: router.routerDelegate,
            child: IslandHost(child: c!),
          ),
        ),
      ),
    );
    await settle(tester);
    if (playing) {
      unawaited(h.player.playQueue(tracks));
      await settle(tester);
    }
  }

  Future<void> ctrlM(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
  }

  uiTest('Ctrl+M switches; the page and the sidebar come back as they were', (
    tester,
  ) async {
    await pump(tester);
    router.go('/settings');
    await settle(tester);
    await tester.tap(find.byKey(const Key('sidebar.toggle')));
    await settle(tester);
    final shell = tester.state(find.byType(DesktopShell));

    await ctrlM(tester);
    expect(mini, findsOneWidget);
    expect(find.byType(DesktopShell), findsNothing); // offstage
    expect(tester.takeException(), isNull);

    await ctrlM(tester);
    expect(mini, findsNothing);
    expect(window.calls, ['enter 240x240', 'leave']);
    expect(tester.state(find.byType(DesktopShell)), same(shell));
    expect(router.state.uri.path, '/settings');
    expect(tester.getSize(find.byType(Sidebar)).width, Sidebar.collapsedWidth);
    expect(tester.takeException(), isNull);
    // The shell's shortcuts work again.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester);
    expect(h.player.state.playing, isFalse);
  });

  uiTest('Space pauses, once, in the mini player', (tester) async {
    await pump(tester);
    await ctrlM(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester);
    expect(h.player.state.playing, isFalse);
  });

  uiTest('the player bar button opens it', (tester) async {
    await pump(tester);
    await tester.tap(button);
    await settle(tester);
    expect(mini, findsOneWidget);
  });

  uiTest('without a song the button is off', (tester) async {
    await pump(tester, playing: false);
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    await ctrlM(tester);
    expect(mini, findsNothing);
  });

  uiTest('a wide Android window has none', (tester) async {
    await pump(tester, desktop: false);
    expect(button, findsNothing);
    await ctrlM(tester);
    expect(window.calls, isEmpty);
  });

  uiTest('a dialog brings the big window back, and holds it', (tester) async {
    await pump(tester);
    await ctrlM(tester);
    final context = router.routerDelegate.navigatorKey.currentContext!;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('Update?')),
      ),
    );
    await settle(tester);
    expect(mini, findsNothing);
    expect(find.text('Update?'), findsOneWidget);

    await ctrlM(tester);
    expect(mini, findsNothing);
    router.routerDelegate.navigatorKey.currentState!.pop();
    await settle(tester);
    await ctrlM(tester);
    expect(mini, findsOneWidget);
  });

  uiTest('going to a page brings the big window back', (tester) async {
    await pump(tester);
    await ctrlM(tester);
    router.go('/library');
    await settle(tester);
    expect(mini, findsNothing);
    expect(router.state.uri.path, '/library');
  });
}
