import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/providers.dart';
import 'package:songies/room/room_protocol.dart';
import 'package:songies/theme/app_theme.dart';
import 'package:songies/theme/theme_spec.dart';
import 'package:songies/ui/mini_player/mini_player_mode.dart';
import 'package:songies/ui/mini_player/mini_player_view.dart';
import 'package:songies/ui/mini_player/mini_window.dart';
import 'package:songies/ui/room/room_button.dart';

import '../../helpers/fake_mini_window.dart';
import '../../helpers/ui_harness.dart';

void main() {
  late UiHarness h;
  late FakeMiniWindow window;
  late FakeWindowControls controls;
  setUp(() async {
    h = await UiHarness.create();
    window = FakeMiniWindow();
    controls = FakeWindowControls();
  });
  tearDown(() => h.dispose());

  Finder key(String name) => find.byKey(Key('mini.$name'));

  for (final style in MiniPlayerStyle.values) {
    group(style.label, () {
      Future<ProviderContainer> pump(
        WidgetTester tester, {
        bool playing = true,
        String title = 'Song one',
        double textScale = 1,
        RoomRole? role,
        bool held = false,
      }) async {
        tester.view.physicalSize = style.size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ...h.overrides,
              miniWindowProvider.overrideWithValue(window),
              windowControlsProvider.overrideWithValue(controls),
              hasCustomTitleBarProvider.overrideWithValue(true),
              if (role != null) ...[
                roomGuestRoleProvider.overrideWithValue(role),
                roomGuestHeldProvider.overrideWithValue(held),
              ],
            ],
            child: MaterialApp(
              theme: buildThemeData(ThemeSpec.builtInDefault),
              // Outside the navigator, as in the app.
              builder: (_, _) => MiniPlayerView(style: style),
              home: const SizedBox(),
            ),
          ),
        );
        if (playing) {
          await real(tester, () async {
            await h.addTrack('t1', title: title);
            await h.addTrack('t2', title: 'Song two');
            await h.player.playQueue(await h.db.select(h.db.tracks).get());
          });
          h.backend.setDuration(const Duration(seconds: 200));
        }
        await settle(tester);
        return ProviderScope.containerOf(
          tester.element(find.byType(MiniPlayerView)),
        );
      }

      double opacity(WidgetTester tester) => tester
          .widget<AnimatedOpacity>(
            find.descendant(
              of: key('controls'),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity;

      Future<TestGesture> hover(WidgetTester tester) async {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(-10, -10));
        addTearDown(mouse.removePointer);
        await mouse.moveTo(style.size.center(Offset.zero));
        await settle(tester);
        return mouse;
      }

      uiTest('shows the name; the controls only under the mouse', (
        tester,
      ) async {
        await pump(tester);
        expect(find.text('Song one'), findsOneWidget);
        expect(opacity(tester), 0);
        // Hidden, they take no clicks.
        await tester.tapAt(tester.getCenter(key('close')));
        await settle(tester);
        expect(controls.closed, 0);

        final mouse = await hover(tester);
        expect(opacity(tester), 1);
        await mouse.moveTo(const Offset(-10, -10));
        await settle(tester);
        expect(opacity(tester), 0);
      });

      uiTest('the controls drive the player', (tester) async {
        await pump(tester);
        await hover(tester);
        await tester.tap(key('playPause'));
        await settle(tester);
        expect(h.player.state.playing, isFalse);
        await tester.tap(key('next'));
        await settle(tester);
        expect(h.player.state.current?.id, 't2');
        expect(find.text('Song two'), findsOneWidget);
        await tester.tap(key('previous'));
        await settle(tester);
        expect(h.player.state.current?.id, 't1');
      });

      uiTest('the bar seeks', (tester) async {
        await pump(tester);
        await hover(tester);
        await tester.tap(key('seek'));
        await settle(tester);
        expect(h.player.state.position.inSeconds, closeTo(100, 5));
        expect(window.calls, isEmpty);
      });

      uiTest('dragging elsewhere moves the window', (tester) async {
        await pump(tester);
        await tester.dragFrom(const Offset(20, 20), const Offset(60, 30));
        await settle(tester);
        expect(window.calls, ['drag']);
      });

      uiTest('Back and a double-click give the big window back', (
        tester,
      ) async {
        final c = await pump(tester);
        final mode = c.read(miniPlayerOpenProvider.notifier);
        await mode.open();
        await hover(tester);
        await tester.tap(key('back'));
        await settle(tester);
        expect(c.read(miniPlayerOpenProvider), isFalse);

        await mode.open();
        await tester.tapAt(const Offset(20, 20));
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(const Offset(20, 20));
        await settle(tester);
        expect(c.read(miniPlayerOpenProvider), isFalse);
      });

      uiTest('the X closes Songies', (tester) async {
        await pump(tester);
        await hover(tester);
        await tester.tap(key('close'));
        await settle(tester);
        expect(controls.closed, 1);
      });

      uiTest('a long name and large text fit', (tester) async {
        await pump(tester, title: 'A very long name ' * 8, textScale: 2);
        expect(tester.takeException(), isNull);
        await hover(tester);
        expect(tester.takeException(), isNull);
      });

      uiTest('without a song: the app name and the window buttons', (
        tester,
      ) async {
        await pump(tester, playing: false);
        await hover(tester);
        expect(find.text('Songies'), findsOneWidget);
        expect(key('playPause'), findsNothing);
        expect(key('seek'), findsNothing);
        expect(key('back'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      for (final held in [false, true]) {
        uiTest("a room's listener can't control it (held: $held)", (
          tester,
        ) async {
          await pump(tester, role: RoomRole.listener, held: held);
          bool on(String name) =>
              tester
                  .widget<IconButton>(
                    find.descendant(
                      of: key(name),
                      matching: find.byType(IconButton),
                    ),
                  )
                  .onPressed !=
              null;
          expect(on('previous'), isFalse);
          expect(on('next'), isFalse);
          // Holding quiet, play rejoins the room.
          expect(on('playPause'), held);
          expect(tester.widget<Slider>(key('seek')).onChanged, isNull);
        });
      }
    });
  }
}
