import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RendererBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/core/result.dart';
import 'package:songies/innertube/ytm_models.dart';
import 'package:songies/providers.dart';
import 'package:songies/remote/remote_protocol.dart';
import 'package:songies/room/room_protocol.dart';
import 'package:songies/ui/shell/player_bar.dart';
import 'package:songies/ui/widgets/app_menu.dart';
import 'package:songies/ui/widgets/song_menu.dart';

import '../helpers/room_rig.dart';
import '../helpers/ui_harness.dart';

void main() {
  late UiHarness h;
  late RoomRig rig;

  setUp(() async {
    h = await UiHarness.create();
    rig = RoomRig(h);
  });
  tearDown(() => h.dispose());

  /// The player bar, and a button opening a local song's menu.
  Future<void> pump(WidgetTester tester, {double width = 1280}) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      h.app(
        initialLocation: '/',
        extraOverrides: rig.overrides,
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: Center(
                child: Consumer(
                  builder: (context, ref, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: () => showSongMenu(
                          context,
                          ref,
                          MenuSong.track(roomTrack('x', source: 'local')),
                          anchor: const Rect.fromLTWH(400, 300, 1, 1),
                        ),
                        child: const Text('Local song'),
                      ),
                      // What a song row's tap does (search, Home, stats).
                      TextButton(
                        onPressed: () => ref
                            .read(playerInputsProvider)
                            .playQueue([roomTrack('z')]),
                        child: const Text('Tap a song'),
                      ),
                    ],
                  ),
                ),
              ),
              bottomNavigationBar: const PlayerBar(),
            ),
          ),
          GoRoute(
            path: '/ytm/artist/:id',
            builder: (_, s) =>
                Scaffold(body: Text('artist ${s.pathParameters['id']}')),
          ),
        ],
      ),
    );
    await flush(tester);
  }

  bool enabled(WidgetTester tester, String key) =>
      tester
          .widget<IconButton>(
            find.descendant(
              of: find.byKey(Key(key)),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed !=
      null;

  Future<void> openPlayingSongMenu(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Song a'),
      ),
      buttons: 2,
    );
    await tester.pump();
    await flush(tester);
    await tester.pumpAndSettle();
  }

  MenuTile? addToQueue(WidgetTester tester) {
    final f = find.byKey(const Key('songMenu.addToQueue'));
    if (f.evaluate().isEmpty) return null;
    return tester.widget<MenuTile>(f);
  }

  uiTest('tapping the artist opens the artist page', (tester) async {
    h.ytm.radioAnswer = const Ok(
      YtmRadio(
        [],
        null,
        current: YtmSong(
          videoId: 'va',
          title: 'Song a',
          artists: [YtmArtistRef(browseId: 'UCa', name: 'Artist')],
          durationMs: 1000,
        ),
      ),
    );
    await pump(tester);
    await tester.runAsync(() => h.player.playQueue([roomTrack('a')]));
    await flush(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Artist'),
      ),
    );
    await flush(tester);
    await tester.pumpAndSettle();
    expect(find.text('artist UCa'), findsOneWidget);
    await rig.dispose(tester);
  });

  uiTest('no room: the controls work as always', (tester) async {
    await pump(tester);
    await tester.runAsync(() => h.player.playQueue([roomTrack('a')]));
    await flush(tester);
    for (final k in ['shuffle', 'previous', 'next', 'repeat']) {
      expect(enabled(tester, 'playerBar.$k'), isTrue, reason: k);
    }
    await rig.dispose(tester);
  });

  uiTest('the player bar has Lyrics, Queue and Devices, and no room button', (
    tester,
  ) async {
    await pump(tester);
    await tester.runAsync(() => h.player.playQueue([roomTrack('a')]));
    await flush(tester);
    final bar = find.byType(PlayerBar);
    double x(String key) => tester.getCenter(find.byKey(Key(key))).dx;
    for (final k in ['playerBar.lyrics', 'playerBar.queue', 'devices.button']) {
      expect(
        find.descendant(of: bar, matching: find.byKey(Key(k))),
        findsOneWidget,
        reason: k,
      );
    }
    expect(x('playerBar.lyrics'), lessThan(x('playerBar.queue')));
    expect(x('playerBar.queue'), lessThan(x('devices.button')));
    expect(x('devices.button'), lessThan(x('playerBar.volume')));
    expect(find.byKey(const Key('room.button')), findsNothing);
    // The Queue button stays on this page; Now Playing opens from the cover.
    await tester.tap(find.byKey(const Key('playerBar.queue')));
    await flush(tester);
    await tester.pumpAndSettle();
    expect(find.text('Local song'), findsOneWidget);
    await rig.dispose(tester);
  });

  /// The mouse cursor shown over [finder]'s centre.
  Future<MouseCursor?> cursorOver(WidgetTester tester, Finder finder) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(finder));
    await tester.pump();
    return RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
  }

  uiTest('the play button shows the hand cursor', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.full);
    final play = find.byKey(const Key('playerBar.playPause'));
    expect(await cursorOver(tester, play), SystemMouseCursors.click);
    await rig.dispose(tester);
  });

  for (final k in ['playerBar.cover', 'playerBar.title']) {
    uiTest('$k shows the hand cursor (it opens Now Playing)', (tester) async {
      await pump(tester);
      await tester.runAsync(() => h.player.playQueue([roomTrack('a')]));
      await flush(tester);
      expect(
        await cursorOver(tester, find.byKey(Key(k))),
        SystemMouseCursors.click,
      );
      await rig.dispose(tester);
    });
  }

  uiTest('an inert play button keeps the arrow', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.listener);
    final play = find.byKey(const Key('playerBar.playPause'));
    expect(await cursorOver(tester, play), SystemMouseCursors.basic);
    await rig.dispose(tester);
  });

  uiTest('a listener\'s controls are dimmed and inert', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.listener);
    expect(h.player.state.current?.title, 'Song a');
    for (final k in ['shuffle', 'previous', 'next', 'repeat']) {
      expect(enabled(tester, 'playerBar.$k'), isFalse, reason: k);
    }
    final play = tester.widget<GestureDetector>(
      find.byKey(const Key('playerBar.playPause')),
    );
    expect(play.onTap, isNull);
    expect(
      tester
          .widget<Slider>(find.byKey(const Key('playerBar.scrubber')))
          .onChanged,
      isNull,
    );
    // Volume stays each person's own.
    expect(
      tester
          .widget<Slider>(find.byKey(const Key('playerBar.volume')))
          .onChanged,
      isNotNull,
    );
    await rig.dispose(tester);
  });

  uiTest('a held listener\'s play button rejoins the room', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.listener);
    GestureDetector play() => tester.widget<GestureDetector>(
      find.byKey(const Key('playerBar.playPause')),
    );
    // Headphones out: this device goes quiet on its own.
    await rig.run(tester, rig.service!.guestView!.holdLocally());
    expect(h.player.state.playing, isFalse);
    expect(play().onTap, isNotNull);
    expect(enabled(tester, 'playerBar.next'), isFalse);

    rig.hub.sent.clear();
    await tester.tap(find.byKey(const Key('playerBar.playPause')));
    await rig.run(tester, Future.value());
    expect(h.player.state.playing, isTrue);
    expect(rig.hostPlayer.state.playing, isTrue);
    expect(rig.hub.sent.whereType<RoomRequestMsg>(), isEmpty);
    // In step again: a listener cannot pause the room.
    expect(play().onTap, isNull);
    await rig.dispose(tester);
  });

  uiTest('full control: the controls work, through the host', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.full);
    expect(enabled(tester, 'playerBar.next'), isTrue);
    expect(rig.hostPlayer.state.playing, isTrue);
    await tester.tap(find.byKey(const Key('playerBar.playPause')));
    await rig.run(tester, Future.value());
    expect(rig.hostPlayer.state.playing, isFalse);
    await rig.dispose(tester);
  });

  uiTest('a listener\'s song menu has no Add to queue', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.listener);
    await openPlayingSongMenu(tester);
    expect(find.byKey(const Key('songMenu.addToPlaylist')), findsOneWidget);
    expect(addToQueue(tester), isNull);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await rig.dispose(tester);
  });

  uiTest('Queue: Add to queue adds to the room\'s queue', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.queue);
    await openPlayingSongMenu(tester);
    expect(addToQueue(tester)!.enabled, isTrue);
    await tester.tap(find.byKey(const Key('songMenu.addToQueue')));
    await rig.run(tester, Future.value());
    expect(rig.hostPlayer.state.queue.map((t) => t.title), [
      'Song a',
      'Song a',
    ]);
    // The guest's own queue follows the host's, not the menu.
    expect(h.player.state.queue.length, 2);
    await rig.dispose(tester);
  });

  uiTest('Queue: Add to queue is greyed for a local song', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.queue);
    await tester.tap(find.text('Local song'));
    await tester.pump();
    await flush(tester);
    await tester.pumpAndSettle();
    expect(addToQueue(tester)!.enabled, isFalse);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await rig.dispose(tester);
  });

  uiTest('a listener\'s song tap doesn\'t replace its queue', (tester) async {
    await pump(tester);
    await rig.joinAs(tester, RoomRole.listener);
    await tester.tap(find.text('Tap a song'));
    await rig.run(tester, Future.value());
    expect(h.player.state.queue.map((t) => t.id), ['a']);
    expect(h.player.state.playing, isTrue);
    expect(rig.hostPlayer.state.queue.map((t) => t.id), ['a']);
    await rig.dispose(tester);
  });

  uiTest('no room: a song tap plays it here', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Tap a song'));
    await rig.run(tester, Future.value());
    expect(h.player.state.current?.id, 'z');
    await rig.dispose(tester);
  });

  Future<void> deskOnline() => rig.remoteHub
      .channelFor('o')
      .join(
        const RemotePresence(
          deviceId: 'o',
          name: 'Desk',
          platform: 'linux',
          appVersion: '1.0.0',
          playing: false,
        ),
      );

  Future<void> closeMenu(WidgetTester tester) async {
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
  }

  uiTest('no room: the picker and the song menu offer the other device', (
    tester,
  ) async {
    await deskOnline();
    await pump(tester);
    await tester.tap(find.byKey(const Key('devices.button')));
    await settle(tester);
    expect(find.text('Desk'), findsOneWidget);
    expect(find.text('Leave the room to control another device'), findsNothing);
    await closeMenu(tester);
    await tester.tap(find.text('Local song'));
    await tester.pump();
    await flush(tester);
    await tester.pumpAndSettle();
    expect(find.text('Play on Desk'), findsOneWidget);
    await closeMenu(tester);
    await rig.dispose(tester);
  });

  for (final hosting in [false, true]) {
    uiTest('in a room (${hosting ? 'hosting' : 'guesting'}): other devices '
        'are greyed and the song menu has no Play on', (tester) async {
      await deskOnline();
      await pump(tester);
      if (hosting) {
        await rig.run(
          tester,
          containerOf(tester)
              .read(roomServiceProvider)
              .open(userId: 'u1', name: 'me', play: [roomTrack('a')]),
        );
      } else {
        await rig.joinAs(tester, RoomRole.full);
      }
      await tester.tap(find.byKey(const Key('devices.button')));
      await settle(tester);
      expect(
        find.text('Leave the room to control another device'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('devices.device.o')));
      await settle(tester);
      // Disabled: the menu is still open and nothing is controlled.
      expect(
        find.text('Leave the room to control another device'),
        findsOneWidget,
      );
      expect(containerOf(tester).read(remoteLinkProvider).value, isNull);
      await closeMenu(tester);
      expect(h.player.state.playing, isTrue);
      await openPlayingSongMenu(tester);
      expect(find.byKey(const Key('songMenu.addToPlaylist')), findsOneWidget);
      expect(find.text('Play on Desk'), findsNothing);
      await closeMenu(tester);
      await rig.dispose(tester);
    });
  }

  for (final width in [720.0, 740.0, 770.0]) {
    uiTest('signed in at ${width.toInt()} px the bar fits, in a room too', (
      tester,
    ) async {
      await deskOnline();
      await pump(tester, width: width);
      await tester.runAsync(() => h.player.playQueue([roomTrack('a')]));
      await flush(tester);
      expect(find.byKey(const Key('playerBar.queue')), findsOneWidget);
      expect(find.byKey(const Key('devices.button')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await rig.joinAs(tester, RoomRole.full);
      expect(tester.takeException(), isNull);
      await rig.dispose(tester);
    });
  }
}
