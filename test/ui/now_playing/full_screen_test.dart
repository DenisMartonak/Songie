import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/providers.dart';
import 'package:songies/ui/now_playing/now_playing_page.dart';
import 'package:songies/ui/shell/window_controls.dart';

import '../../helpers/ui_harness.dart';

class _Window implements WindowControls {
  final calls = <bool>[];
  bool fails = false;
  final changes = StreamController<bool>.broadcast();

  @override
  Future<void> setFullScreen(bool on) async {
    calls.add(on);
    if (fails) throw StateError('no fullscreen here');
    changes.add(on);
  }

  @override
  Stream<bool> get fullScreenChanges => changes.stream;
  @override
  Future<void> minimize() async {}
  @override
  Future<void> maximizeOrRestore() async {}
  @override
  Future<void> close() async {}
  @override
  Future<bool> isMaximized() async => false;
  @override
  Stream<bool> get maximizedChanges => const Stream.empty();
}

void main() {
  late UiHarness h;
  late _Window window;

  setUp(() async {
    h = await UiHarness.create();
    window = _Window();
  });
  tearDown(() async {
    await window.changes.close();
    await h.dispose();
  });

  final button = find.byKey(const Key('nowPlaying.fullScreen'));
  final minimize = find.byKey(const Key('window.minimize'));

  Future<GoRouter> pump(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    bool titleBar = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await real(tester, () => h.addTrack('t1', title: 'Song one'));
    await tester.pumpWidget(
      h.app(
        initialLocation: '/',
        extraOverrides: [
          windowControlsProvider.overrideWithValue(window),
          hasCustomTitleBarProvider.overrideWithValue(titleBar),
        ],
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('Shell stub')),
          ),
          GoRoute(path: '/now-playing', pageBuilder: nowPlayingPage),
        ],
      ),
    );
    final router = GoRouter.of(tester.element(find.text('Shell stub')));
    unawaited(router.push('/now-playing'));
    await settle(tester);
    await real(tester, () async {
      await h.player.playQueue(await h.db.select(h.db.tracks).get());
    });
    await settle(tester);
    return router;
  }

  uiTest('the button goes fullscreen and back', (tester) async {
    await pump(tester);
    expect(minimize, findsOneWidget);
    await tester.tap(button);
    await settle(tester);
    expect(window.calls, [true]);
    // There is no window to move or minimize now.
    expect(minimize, findsNothing);

    await tester.tap(button);
    await settle(tester);
    expect(window.calls, [true, false]);
    expect(minimize, findsOneWidget);
  });

  uiTest('F11 switches, Esc only leaves', (tester) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(window.calls, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(window.calls, [true, false, true, false]);
    expect(find.byType(NowPlayingPage), findsOneWidget);
  });

  uiTest('Esc closes an open menu first', (tester) async {
    await pump(tester);
    await tester.tap(button);
    await settle(tester);
    await tester.tap(find.byKey(const Key('nowPlaying.more')));
    await settle(tester);
    expect(find.byKey(const Key('songMenu.sheet')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byKey(const Key('songMenu.sheet')), findsNothing);
    expect(window.calls, [true]);
  });

  uiTest('leaving the player leaves fullscreen', (tester) async {
    await pump(tester);
    await tester.tap(button);
    await settle(tester);
    await tester.tap(find.byKey(const Key('nowPlaying.close')));
    await settle(tester);
    expect(find.byType(NowPlayingPage), findsNothing);
    expect(window.calls, [true, false]);
  });

  uiTest('leaving the player in a window asks for nothing', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('nowPlaying.close')));
    await settle(tester);
    expect(window.calls, isEmpty);
  });

  uiTest('the window manager ending it brings the window buttons back', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(button);
    await settle(tester);
    window.changes.add(false);
    await settle(tester);
    expect(minimize, findsOneWidget);
  });

  uiTest('a window that refuses stays a window', (tester) async {
    window.fails = true;
    await pump(tester);
    await tester.tap(button);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(minimize, findsOneWidget);
  });

  uiTest('none on a wide Android window or a phone', (tester) async {
    await pump(tester, titleBar: false);
    expect(button, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await settle(tester);
    expect(window.calls, isEmpty);
  });
}
