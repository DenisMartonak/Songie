// Multi-select on desktop (SON-62).
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/library/favorites.dart';
import 'package:songies/ui/playlist/playlist_page.dart';

import '../helpers/ui_harness.dart';

void main() {
  late UiHarness h;
  late String id;

  setUp(() async => h = await UiHarness.create());
  tearDown(() => h.dispose());

  /// [uiTest] on [platform].
  void on(
    String name,
    Future<void> Function(WidgetTester) body, {
    TargetPlatform platform = TargetPlatform.linux,
  }) => uiTest(name, (tester) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  /// "Road trip" with Song t1 to Song t5.
  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1000, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    id = await real(tester, () async {
      final ids = [for (var i = 1; i <= 5; i++) 't$i'];
      for (final t in ids) {
        await h.addTrack(t);
      }
      return h.addPlaylist('Road trip', ids);
    });
    await tester.pumpWidget(
      h.app(
        initialLocation: '/playlist/$id',
        routes: [
          GoRoute(
            path: '/playlist/:id',
            builder: (_, state) =>
                Scaffold(body: PlaylistPage(id: state.pathParameters['id']!)),
          ),
          GoRoute(
            path: '/search',
            builder: (_, _) => const Scaffold(body: Text('Search stub')),
          ),
        ],
      ),
    );
    await settle(tester);
  }

  final bar = find.byKey(const Key('selection.bar'));
  Finder song(int i) => find.text('Song t$i');

  Future<void> click(
    WidgetTester tester,
    Finder what, {
    bool ctrl = false,
    bool shift = false,
  }) async {
    if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(what);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
  }

  Future<void> ctrlA(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await settle(tester);
  }

  Future<List<String>> order(WidgetTester tester, [String? playlist]) =>
      real(tester, () => h.orderOf(playlist ?? id));

  List<String> queue() => [for (final t in h.player.state.queue) t.id];

  /// Opens the right-click menu of [what].
  Future<void> rightClick(WidgetTester tester, Finder what) async {
    await tester.tap(what, buttons: kSecondaryButton);
    await settle(tester);
  }

  on('Ctrl+click selects and unselects, and plays nothing', (tester) async {
    await pump(tester);
    expect(bar, findsNothing);
    await click(tester, song(1), ctrl: true);
    await click(tester, song(3), ctrl: true);
    expect(find.text('2 selected'), findsOneWidget);
    await click(tester, song(1), ctrl: true);
    expect(find.text('1 selected'), findsOneWidget);
    await click(tester, song(3), ctrl: true);
    expect(bar, findsNothing);
    expect(h.player.state.current, isNull);
  });

  on("Ctrl+click on a row's artist selects the row too", (tester) async {
    await pump(tester);
    await click(tester, find.text('Artist').first, ctrl: true);
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Search stub'), findsNothing);
  });

  on('Shift+click selects the range from the last click, either way', (
    tester,
  ) async {
    await pump(tester);
    await click(tester, song(3), ctrl: true);
    await click(tester, song(5), shift: true);
    expect(find.text('3 selected'), findsOneWidget);
    // Another one moves the range's end.
    await click(tester, song(2), shift: true);
    expect(find.text('2 selected'), findsOneWidget);
    // With Ctrl it adds.
    await click(tester, song(5), ctrl: true);
    await click(tester, song(4), ctrl: true, shift: true);
    expect(find.text('4 selected'), findsOneWidget);
  });

  on('Shift+click with nothing selected selects that song', (tester) async {
    await pump(tester);
    await click(tester, song(2), shift: true);
    expect(find.text('1 selected'), findsOneWidget);
  });

  on('a plain click clears the selection and plays', (tester) async {
    await pump(tester);
    await click(tester, song(1), ctrl: true);
    await tester.tap(song(2));
    await flush(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(bar, findsNothing);
    expect(h.player.state.current?.id, 't2');
    await real(tester, h.player.pause);
  });

  on('Ctrl+A selects all shown; Esc and the X clear', (tester) async {
    await pump(tester);
    await ctrlA(tester);
    expect(find.text('5 selected'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(bar, findsNothing);
    await ctrlA(tester);
    await tapKey(tester, 'selection.clear');
    expect(bar, findsNothing);
  });

  on('typing in the search field keeps Ctrl+A and Esc to itself', (
    tester,
  ) async {
    await pump(tester);
    await click(tester, song(1), ctrl: true);
    await tester.enterText(find.byKey(const Key('playlist.search')), 'Song');
    await settle(tester);
    await ctrlA(tester);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('1 selected'), findsOneWidget);
  });

  on('only the rows shown count; the others come back with them', (
    tester,
  ) async {
    await pump(tester);
    await ctrlA(tester);
    final search = find.byKey(const Key('playlist.search'));
    await tester.enterText(search, 't4');
    await settle(tester);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.enterText(search, '');
    await settle(tester);
    expect(find.text('5 selected'), findsOneWidget);
  });

  on('a selected song removed elsewhere no longer counts', (tester) async {
    await pump(tester);
    await ctrlA(tester);
    // On the test's clock: the page listens to the database.
    final entry = h.repo.watchPlaylistTracks(id).first;
    await flush(tester);
    final removed = h.repo.removeEntry((await entry).first.entryId);
    await settle(tester);
    await removed;
    expect(find.text('4 selected'), findsOneWidget);
  });

  on('Add to queue takes them in the order shown', (tester) async {
    await pump(tester);
    await click(tester, song(4), ctrl: true);
    await click(tester, song(2), ctrl: true);
    await tapKey(tester, 'selection.queue');
    expect(queue(), ['t2', 't4']);
    expect(find.text('Added 2 songs to queue'), findsOneWidget);
    // Still selected, for the next thing to do with them.
    expect(find.text('2 selected'), findsOneWidget);
  });

  on('Remove takes them all out with one Undo', (tester) async {
    await pump(tester);
    for (final i in [1, 3, 5]) {
      await click(tester, song(i), ctrl: true);
    }
    await tapKey(tester, 'selection.remove');
    expect(await order(tester), ['t2', 't4']);
    expect(find.text('Removed 3 songs'), findsOneWidget);
    expect(bar, findsNothing);

    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(await order(tester), ['t1', 't2', 't3', 't4', 't5']);
    expect(song(1), findsOneWidget);
    expect(bar, findsNothing);
  });

  on('Add to playlist adds only the songs it lacks', (tester) async {
    await pump(tester);
    // On the test's clock: the page listens to the database.
    final made = h.addPlaylist('Gym', ['t2']);
    await settle(tester);
    final gym = await made;
    for (final i in [1, 2, 3]) {
      await click(tester, song(i), ctrl: true);
    }
    await tapKey(tester, 'selection.playlist');
    expect(find.text('Add 3 songs to'), findsOneWidget);
    await tapKey(tester, 'addToPlaylist.$gym');
    await tapKey(tester, 'addToPlaylist.save');
    expect(await order(tester, gym), ['t2', 't1', 't3']);
    expect(find.text('Added 2 songs to Gym'), findsOneWidget);
    expect(await order(tester), hasLength(5));
  });

  on('Add to playlist adds them to Favorites in order', (tester) async {
    await pump(tester);
    await click(tester, song(2), ctrl: true);
    await click(tester, song(4), ctrl: true);
    await tapKey(tester, 'selection.playlist');
    await tapKey(tester, 'addToPlaylist.favorites');
    await tapKey(tester, 'addToPlaylist.save');
    expect(await order(tester, kFavoritesPlaylistId), ['t2', 't4']);
  });

  on('Download shows for YouTube songs only, and queues just those', (
    tester,
  ) async {
    await pump(tester);
    await click(tester, song(1), ctrl: true);
    expect(find.byKey(const Key('selection.download')), findsNothing);
    final update = h.db.customUpdate(
      "update tracks set source = 'yt' where id in ('t2','t3')",
      updates: {h.db.tracks},
    );
    await settle(tester);
    await update;
    await click(tester, song(2), ctrl: true);
    await click(tester, song(3), ctrl: true);
    await tapKey(tester, 'selection.download');
    expect(h.downloadRepo.calls, ['downloadTrack(t2)', 'downloadTrack(t3)']);
    expect(find.text('Downloading 2 songs'), findsOneWidget);
  });

  on('right-click on a selected song opens the menu for all of them', (
    tester,
  ) async {
    await pump(tester);
    await click(tester, song(1), ctrl: true);
    await click(tester, song(2), ctrl: true);
    await rightClick(tester, song(2));
    expect(find.byKey(const Key('selection.menu')), findsOneWidget);

    // Esc closes the menu, and leaves the selection.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byKey(const Key('selection.menu')), findsNothing);
    expect(find.text('2 selected'), findsOneWidget);

    await rightClick(tester, song(2));
    await tapKey(tester, 'selectionMenu.remove');
    expect(await order(tester), ['t3', 't4', 't5']);
  });

  on("right-click on another song opens that song's menu", (tester) async {
    await pump(tester);
    await click(tester, song(1), ctrl: true);
    await click(tester, song(2), ctrl: true);
    await rightClick(tester, song(4));
    expect(find.byKey(const Key('selection.menu')), findsNothing);
    expect(find.byKey(const Key('songMenu.card')), findsOneWidget);
  });

  on('a narrow page has the actions as icons', (tester) async {
    await pump(tester, size: const Size(420, 900));
    await click(tester, song(1), ctrl: true);
    expect(tester.takeException(), isNull);
    expect(find.text('Add to queue'), findsNothing);
    await tapKey(tester, 'selection.queue');
    expect(queue(), ['t1']);
  });

  on('on Android a click with Ctrl held just plays', (tester) async {
    await pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(song(2));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await flush(tester);
    expect(h.player.state.current?.id, 't2');
    expect(bar, findsNothing);
    await real(tester, h.player.pause);
    await flush(tester);
  }, platform: TargetPlatform.android);
}
