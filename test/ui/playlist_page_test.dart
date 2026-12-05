import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/core/result.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/data/database.dart';
import 'package:songies/library/art_cache.dart';
import 'package:songies/library/library_repository.dart';
import 'package:songies/library/library_scanner.dart';
import 'package:songies/providers.dart';
import 'package:songies/remote/remote_protocol.dart';
import 'package:songies/room/room_service.dart';
import 'package:songies/theme/app_theme.dart';
import 'package:songies/theme/contrast.dart';
import 'package:songies/theme/cover_palette.dart';
import 'package:songies/ui/downloads/download_toggle.dart';
import 'package:songies/ui/motion/equalizer_bars.dart';
import 'package:songies/ui/motion/pressable.dart';
import 'package:songies/ui/motion/shimmer.dart';
import 'package:songies/ui/library/pickers.dart';
import 'package:songies/ui/library/add_songs_sheet.dart';
import 'package:songies/ui/playlist/playlist_page.dart';
import 'package:songies/ui/playlist/playlist_view.dart';
import 'package:songies/ui/shell/right_pane_state.dart';
import 'package:songies/ui/widgets/app_menu.dart';
import 'package:songies/ui/widgets/artwork.dart';
import 'package:songies/library/favorites.dart';

import '../helpers/remote_menu_rig.dart';
import '../helpers/room_rig.dart';
import '../helpers/test_db.dart';
import '../helpers/ui_harness.dart';

void main() {
  late UiHarness h;

  setUp(() async => h = await UiHarness.create());
  tearDown(() => h.dispose());

  Future<void> pumpPage(
    WidgetTester tester,
    String playlistId, {
    Size size = const Size(800, 900),
    List<Override> extraOverrides = const [],
    MediaQueryData Function(MediaQueryData)? media,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      h.app(
        initialLocation: '/playlist/$playlistId',
        routes: [
          GoRoute(
            path: '/playlist/:id',
            builder: (context, state) {
              final page = Scaffold(
                body: PlaylistPage(id: state.pathParameters['id']!),
              );
              if (media == null) return page;
              return MediaQuery(
                data: media(MediaQuery.of(context)),
                child: page,
              );
            },
          ),
          GoRoute(
            path: '/library',
            builder: (_, _) => const Scaffold(body: Text('Library stub')),
          ),
          GoRoute(
            path: '/search',
            builder: (_, _) => Scaffold(
              body: Consumer(
                builder: (_, ref, _) =>
                    Text('search: ${ref.watch(searchQueryProvider)}'),
              ),
            ),
          ),
        ],
        extraOverrides: extraOverrides,
      ),
    );
    await settle(tester);
  }

  Future<List<String>> order(WidgetTester tester, String id) =>
      real(tester, () => h.orderOf(id));

  /// Three 200 s songs in a playlist called "Road trip".
  Future<String> threeSongs(WidgetTester tester) => real(tester, () async {
    await h.addTrack('t1');
    await h.addTrack('t2');
    await h.addTrack('t3');
    return h.addPlaylist('Road trip', ['t1', 't2', 't3']);
  });

  List<String?> shownTitles(WidgetTester tester) => [
    for (final t in tester.widgetList<Text>(find.textContaining('Song t')))
      t.data,
  ];

  uiTest('shows the header and the rows in position order', (tester) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);

    expect(find.text('Road trip'), findsOneWidget);
    expect(find.text('Local playlist'), findsOneWidget);
    expect(find.text('3 songs'), findsOneWidget);
    expect(find.text('10 min'), findsOneWidget);
    expect(shownTitles(tester), ['Song t1', 'Song t2', 'Song t3']);
    expect(find.text('3:20'), findsNWidgets(3));
  });

  uiTest(
    'tapping a track\'s artist opens the artist; tapping its title plays',
    (tester) async {
      final id = await threeSongs(tester);
      await pumpPage(tester, id);

      // A local track has no artist page of its own: Search for the name.
      await tester.tap(find.text('Artist').first);
      await settle(tester);
      expect(find.text('search: Artist'), findsOneWidget);
      expect(h.player.state.current, isNull);

      GoRouter.of(tester.element(find.text('search: Artist')))
          .go('/playlist/$id');
      await settle(tester);
      await tester.tap(find.text('Song t2'));
      await settle(tester);
      expect(h.player.state.current?.id, 't2');
    },
  );

  uiTest('dragging row 3 above row 1 reorders the playlist', (tester) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);

    await tester.timedDrag(
      find.byIcon(Icons.drag_handle).at(2),
      const Offset(0, -150),
      const Duration(milliseconds: 600),
    );
    await settle(tester);

    expect(await order(tester, id), ['t3', 't1', 't2']);
    expect(shownTitles(tester), ['Song t3', 'Song t1', 'Song t2']);
  });

  uiTest('swipe-removing a row can be undone to the same place', (
    tester,
  ) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);

    await tester.drag(find.text('Song t2'), const Offset(-700, 0));
    await settle(tester);
    expect(find.text('Song t2'), findsNothing);
    expect(await order(tester, id), ['t1', 't3']);
    expect(find.text('2 songs'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(await order(tester, id), ['t1', 't2', 't3']);
    expect(find.text('Song t2'), findsOneWidget);
  });

  uiTest('swiping a row right adds it to the queue and keeps it', (
    tester,
  ) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);

    await tester.drag(find.text('Song t2'), const Offset(700, 0));
    await settle(tester);
    expect(find.text('Song t2'), findsOneWidget);
    expect(await order(tester, id), ['t1', 't2', 't3']);
    expect(find.text('Added to queue'), findsOneWidget);
    expect([for (final t in h.player.state.queue) t.id], ['t2']);
    // About one song, so the island shows its cover, not a check.
    final island = find.byKey(const Key('island'));
    expect(
      find.descendant(of: island, matching: find.byType(Artwork)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: island,
        matching: find.byIcon(Icons.check_circle_rounded),
      ),
      findsNothing,
    );
  });

  group('Play on', () {
    Future<void> menu(WidgetTester tester, RemoteMenuRig rig, String id) async {
      await pumpPage(tester, id, extraOverrides: rig.overrides);
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
    }

    uiTest('no Play on entries when alone', (tester) async {
      final id = await threeSongs(tester);
      await menu(tester, RemoteMenuRig(h), id);
      expect(find.text('Add songs'), findsOneWidget);
      expect(find.textContaining('Play on'), findsNothing);
      expect(find.textContaining('Add to queue on'), findsNothing);
    });

    uiTest('an incompatible device gets no entry', (tester) async {
      final id = await threeSongs(tester);
      final rig = RemoteMenuRig(h);
      await rig.join('d1', 'Desk');
      await rig.join('d2', 'Old', v: kRemoteProtocol + 1);
      await menu(tester, rig, id);
      expect(find.text('Play on Desk'), findsOneWidget);
      expect(find.text('Play on Old'), findsNothing);
    });

    uiTest('Play on Desk sends the playlist track ids and its id', (
      tester,
    ) async {
      final id = await threeSongs(tester);
      final rig = RemoteMenuRig(h);
      await rig.join('d1', 'Desk');
      await menu(tester, rig, id);
      await tester.tap(find.text('Play on Desk'));
      await settle(tester);
      final c = rig.commands.single;
      expect(c.to, 'd1');
      expect(c.op, RemoteOp.playTracks);
      expect(c.args, {
        'ids': ['t1', 't2', 't3'],
        'start': 0,
        'playlist': id,
      });
      expect(h.cloudSync.syncNowCalls, 1);
      expect(h.player.state.queue, isEmpty);
      expect(find.text('Playing on Desk'), findsOneWidget);
    });

    uiTest('Add to queue on Desk sends addNext with the ids', (tester) async {
      final id = await threeSongs(tester);
      final rig = RemoteMenuRig(h);
      await rig.join('d1', 'Desk');
      await menu(tester, rig, id);
      await tester.tap(find.text('Add to queue on Desk'));
      await settle(tester);
      final c = rig.commands.single;
      expect(c.op, RemoteOp.addNext);
      expect(c.args, {
        'ids': ['t1', 't2', 't3'],
      });
      expect(find.text('Added to queue on Desk'), findsOneWidget);
    });
  });

  group('in a room', () {
    late RoomRig rig;

    setUp(() => rig = RoomRig(h));

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
    }

    uiTest('no Play on while hosting; Add to queue on stays', (tester) async {
      final id = await threeSongs(tester);
      await rig.remoteHub
          .channelFor('d1')
          .join(
            const RemotePresence(
              deviceId: 'd1',
              name: 'Desk',
              platform: 'linux',
              appVersion: '1.0.0',
              playing: false,
            ),
          );
      await pumpPage(tester, id, extraOverrides: rig.overrides);
      await rig.run(
        tester,
        containerOf(tester)
            .read(roomServiceProvider)
            .open(userId: 'u1', name: 'me'),
      );
      await openMenu(tester);
      expect(find.text('Add to queue on Desk'), findsOneWidget);
      expect(find.text('Play on Desk'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await settle(tester);
      await rig.dispose(tester);
    });

    uiTest('Listen together while another open is under way does nothing', (
      tester,
    ) async {
      final id = await threeSongs(tester);
      await pumpPage(tester, id, extraOverrides: rig.overrides);
      final service = containerOf(tester).read(roomServiceProvider);
      final gate = rig.backend.openGate = Completer<void>();
      final first = service.open(userId: 'u1', name: 'me');
      await tester.pump();
      await openMenu(tester);
      await tester.tap(find.byKey(const Key('playlist.listenTogether')));
      await settle(tester);
      expect(tester.takeException(), isNull);
      gate.complete();
      await rig.run(tester, first);
      expect(rig.backend.calls.where((c) => c == 'open'), hasLength(1));
      await rig.dispose(tester);
    });
    uiTest('Listen together on the desktop ends with the right pane on '
        'Friends, no dialog', (tester) async {
      final id = await threeSongs(tester);
      await pumpPage(tester, id, extraOverrides: rig.overrides);
      final container = containerOf(tester);
      // Keeps the setting loaded, as the desktop shell does.
      final sub = container.listen(rightPaneOpenProvider, (_, _) {});
      addTearDown(sub.close);
      container
          .read(rightPaneContentProvider.notifier)
          .show(RightPaneContent.lyrics);
      await real(
        tester,
        () => SettingsRepository(h.db).setBool(kRightPaneOpen, false),
      );
      Future<void> until(bool? open) async {
        for (var i = 0; i < 10; i++) {
          if (container.read(rightPaneOpenProvider) == open) return;
          await tester.runAsync(() => pumpEventQueue());
          await tester.pump();
        }
      }

      await until(false);
      expect(container.read(rightPaneOpenProvider), isFalse);
      await openMenu(tester);
      await tester.tap(find.byKey(const Key('playlist.listenTogether')));
      await rig.run(tester, Future.value());
      await until(true);
      await settle(tester);
      expect(rig.service!.status, isA<RoomHosting>());
      expect(find.byKey(const Key('room.popup')), findsNothing);
      expect(container.read(rightPaneOpenProvider), isTrue);
      expect(
        container.read(rightPaneContentProvider),
        RightPaneContent.friends,
      );
      await rig.dispose(tester);
    });
  });

  group('cover', () {
    const picked =
        'yt2-cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc.jpg';

    Future<String?> coverOf(WidgetTester tester, String id) => real(
      tester,
      () async => (await (h.db.select(
        h.db.playlists,
      )..where((p) => p.id.equals(id))).getSingle()).coverRef,
    );

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
    }

    uiTest('Change cover stores the picked picture as the cover', (
      tester,
    ) async {
      final id = await threeSongs(tester);
      final art = _FixedArtCache(picked);
      await pumpPage(
        tester,
        id,
        extraOverrides: [
          artCacheProvider.overrideWithValue(art),
          imagePickerProvider.overrideWithValue(
            () async => Uint8List.fromList([1, 2, 3]),
          ),
        ],
      );
      await openMenu(tester);
      expect(find.byKey(const Key('playlist.removeCover')), findsNothing);
      await tester.tap(find.byKey(const Key('playlist.changeCover')));
      await settle(tester);

      expect(art.squareCropped, isTrue);
      expect(await coverOf(tester, id), picked);
      await openMenu(tester);
      await tester.tap(find.byKey(const Key('playlist.removeCover')));
      await settle(tester);
      expect(await coverOf(tester, id), isNull);
    });

    uiTest('a picture that cannot be read says so and keeps the cover', (
      tester,
    ) async {
      final id = await threeSongs(tester);
      await pumpPage(
        tester,
        id,
        extraOverrides: [
          artCacheProvider.overrideWithValue(_FixedArtCache(null)),
          imagePickerProvider.overrideWithValue(
            () async => Uint8List.fromList([1, 2, 3]),
          ),
        ],
      );
      await openMenu(tester);
      await tester.tap(find.byKey(const Key('playlist.changeCover')));
      await settle(tester);
      expect(find.text("Couldn't use that picture"), findsOneWidget);
      expect(await coverOf(tester, id), isNull);
    });

    uiTest('cancelling the picker changes nothing', (tester) async {
      final id = await threeSongs(tester);
      await pumpPage(
        tester,
        id,
        extraOverrides: [
          artCacheProvider.overrideWithValue(_FixedArtCache(picked)),
          imagePickerProvider.overrideWithValue(() async => null),
        ],
      );
      await openMenu(tester);
      await tester.tap(find.byKey(const Key('playlist.changeCover')));
      await settle(tester);
      expect(await coverOf(tester, id), isNull);
    });
  });

  uiTest('undo restores the first and the last row too', (tester) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);

    await tester.drag(find.text('Song t1'), const Offset(-700, 0));
    await settle(tester);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(await order(tester, id), ['t1', 't2', 't3']);

    await tester.drag(find.text('Song t3'), const Offset(-700, 0));
    await settle(tester);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(await order(tester, id), ['t1', 't2', 't3']);
  });

  uiTest('tapping a row plays the playlist from that row', (tester) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);

    await tester.tap(find.text('Song t2'));
    // Playing, the row's equalizer keeps animating: no settling.
    await flush(tester);

    final state = h.player.state;
    expect([for (final t in state.queue) t.id], ['t1', 't2', 't3']);
    expect(state.index, 1);
    expect(state.sourcePlaylistId, id);
  });

  uiTest('Play starts at the top unshuffled; Shuffle turns shuffle on', (
    tester,
  ) async {
    final id = await threeSongs(tester);
    h.player.setShuffle(true);
    await pumpPage(tester, id);

    await tester.tap(find.byKey(const Key('playlist.play')));
    await flush(tester);
    expect(h.player.state.shuffle, isFalse);
    expect([for (final t in h.player.state.queue) t.id], ['t1', 't2', 't3']);
    expect(h.player.state.index, 0);
    expect(h.player.state.sourcePlaylistId, id);

    await tester.tap(find.byKey(const Key('playlist.shuffle')));
    await flush(tester);
    expect(h.player.state.shuffle, isTrue);
    expect(h.player.state.queue, hasLength(3));
    expect(h.player.state.sourcePlaylistId, id);
  });

  uiTest('a missing file is tagged, and tapping it still tries to play it', (
    tester,
  ) async {
    final id = await real(tester, () async {
      await h.addTrack('t1');
      await h.addTrack('t2', missing: true);
      return h.addPlaylist('P', ['t1', 't2']);
    });
    await pumpPage(tester, id);

    expect(find.text('File missing'), findsOneWidget);
    expect(find.text('Locate'), findsOneWidget);

    // The player (not the page) decides: it skips a file that is really gone
    // and reports it, and plays one that came back.
    await tester.tap(find.text('Song t2'));
    // Playing, the row's equalizer keeps animating: no settling.
    await flush(tester);
    expect(h.player.state.queue.map((t) => t.id), ['t1', 't2']);
    expect(h.player.state.current?.id, 't2');
    expect(h.backend.sources, ['/music/t2.mp3']);
  });

  uiTest('Locate with the same file only re-imports it', (tester) async {
    final id = await real(tester, () async {
      await h.addTrack('t1', missing: true);
      return h.addPlaylist('P', ['t1']);
    });
    h.filePicker = () async => '/new/place.mp3';
    h.scanner.onImport = (_) async => const Ok('t1');
    await pumpPage(tester, id);

    await tester.tap(find.text('Locate'));
    await settle(tester);

    expect(h.scanner.imported, ['/new/place.mp3']);
    expect(await order(tester, id), ['t1']);
  });

  uiTest('Locate with a different file swaps the entry track', (tester) async {
    final id = await real(tester, () async {
      await h.addTrack('t1', missing: true);
      await h.addTrack('t2');
      return h.addPlaylist('P', ['t1']);
    });
    h.filePicker = () async => '/new/place.mp3';
    h.scanner.onImport = (_) async => const Ok('t2');
    await pumpPage(tester, id);

    await tester.tap(find.text('Locate'));
    await settle(tester);

    expect(await order(tester, id), ['t2']);
    expect(find.text('File missing'), findsNothing);
    expect(find.text('Song t2'), findsOneWidget);
  });

  uiTest('Locate shows a message when the file cannot be imported', (
    tester,
  ) async {
    final id = await real(tester, () async {
      await h.addTrack('t1', missing: true);
      return h.addPlaylist('P', ['t1']);
    });
    h.filePicker = () async => '/new/place.mp3';
    h.scanner.onImport = (_) async =>
        const Err(Failure(FailureKind.invalidInput, 'Empty file'));
    final originalDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {}; // AppLog echoes to the console.
    await pumpPage(tester, id);

    await tester.tap(find.text('Locate'));
    await settle(tester);

    debugPrint = originalDebugPrint;
    expect(find.text("Couldn't use that file"), findsOneWidget);
    expect(await order(tester, id), ['t1']);
  });

  uiTest('Locate does nothing when the picker is cancelled', (tester) async {
    final id = await real(tester, () async {
      await h.addTrack('t1', missing: true);
      return h.addPlaylist('P', ['t1']);
    });
    await pumpPage(tester, id);

    await tester.tap(find.text('Locate'));
    await settle(tester);
    expect(h.scanner.imported, isEmpty);
  });

  uiTest('undo still places the song after its old neighbour when the '
      'neighbours were reordered meanwhile', (tester) async {
    final id = await real(tester, () async {
      for (final t in ['t1', 't2', 't3', 't4']) {
        await h.addTrack(t);
      }
      return h.addPlaylist('P', ['t1', 't2', 't3', 't4']);
    });
    await pumpPage(tester, id);

    await tester.drag(find.text('Song t2'), const Offset(-700, 0));
    await settle(tester);
    // t3 jumps in front of t1: the removed song's neighbours are now out of
    // order (t1 is after t3).
    await real(tester, () async {
      final entries = await h.repo.watchPlaylistTracks(id).first;
      final t1 = entries.firstWhere((e) => e.track.id == 't1').entryId;
      final t3 = entries.firstWhere((e) => e.track.id == 't3').entryId;
      await h.repo.moveEntry(t3, beforeEntryId: t1);
    });
    await settle(tester);
    expect(await order(tester, id), ['t3', 't1', 't4']);

    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(await order(tester, id), ['t3', 't1', 't2', 't4']);
    expect(find.text("Couldn't restore the song's position"), findsNothing);
  });

  group('Locate on Android (folder based)', () {
    uiTest('scans the chosen folder and stays quiet when the song is found', (
      tester,
    ) async {
      h.locateByFolder = true;
      final id = await real(tester, () async {
        await h.addTrack('t1', missing: true);
        return h.addPlaylist('P', ['t1']);
      });
      h.folderPicker = () async => FolderPicked('/storage/Music');
      h.scanner.onScan = (folder, name) async* {
        // The scan finds the file by content and repairs its local file row.
        await (h.db.update(h.db.localFiles)
              ..where((f) => f.trackId.equals('t1')))
            .write(const LocalFilesCompanion(state: Value('done')));
        yield const ScanProgress(
          found: 1,
          processed: 1,
          added: 0,
          unchanged: 1,
          skipped: 0,
          done: true,
        );
      };
      await pumpPage(tester, id);

      await tester.tap(find.text('Locate'));
      await settle(tester);

      expect(h.scanner.scannedFolders, ['/storage/Music']);
      expect(h.scanner.playlistNames, [null]);
      // The folder is only searched: it must not become a library folder.
      expect(h.scanner.registerFolderFlags, [false]);
      expect(h.scanner.imported, isEmpty, reason: 'no single-file import');
      expect(find.text('File missing'), findsNothing);
      expect(find.textContaining("Couldn't find"), findsNothing);
      expect(await order(tester, id), ['t1']);
    });

    uiTest('says so when the song is not in the folder', (tester) async {
      h.locateByFolder = true;
      final id = await real(tester, () async {
        await h.addTrack('t1', missing: true);
        return h.addPlaylist('P', ['t1']);
      });
      h.folderPicker = () async => FolderPicked('/storage/Music');
      h.scanner.onScan = (folder, name) => Stream.value(
        const ScanProgress(
          found: 3,
          processed: 3,
          added: 3,
          unchanged: 0,
          skipped: 0,
          done: true,
        ),
      );
      await pumpPage(tester, id);

      await tester.tap(find.text('Locate'));
      await settle(tester);

      expect(find.text("Couldn't find that song in Music"), findsOneWidget);
      expect(find.text('File missing'), findsOneWidget);
    });

    uiTest('does nothing when the folder picker is cancelled', (tester) async {
      h.locateByFolder = true;
      final id = await real(tester, () async {
        await h.addTrack('t1', missing: true);
        return h.addPlaylist('P', ['t1']);
      });
      await pumpPage(tester, id);

      await tester.tap(find.text('Locate'));
      await settle(tester);
      expect(h.scanner.scannedFolders, isEmpty);
      expect(h.scanner.imported, isEmpty);
    });

    uiTest('reports a scan that fails', (tester) async {
      h.locateByFolder = true;
      final id = await real(tester, () async {
        await h.addTrack('t1', missing: true);
        return h.addPlaylist('P', ['t1']);
      });
      h.folderPicker = () async => FolderPicked('/storage/Music');
      h.scanner.onScan = (folder, name) => Stream.error(StateError('gone'));
      await pumpPage(tester, id);

      final originalDebugPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) {}; // AppLog echoes to the console.
      await tester.tap(find.text('Locate'));
      await settle(tester);
      debugPrint = originalDebugPrint;

      expect(find.text("Couldn't scan Music"), findsOneWidget);
    });
  });

  uiTest('the playing row shows equalizer bars instead of its number', (
    tester,
  ) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);
    expect(find.byType(EqualizerBars), findsNothing);
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.text('Song t2'));
    await flush(tester);

    final bars = find.byType(EqualizerBars);
    expect(bars, findsOneWidget);
    expect(tester.widget<EqualizerBars>(bars).playing, isTrue);
    expect(find.text('2'), findsNothing);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    final accent = Theme.of(tester.element(bars))
        .extension<SongiesColors>()!
        .accent;
    expect(tester.widget<Text>(find.text('Song t2')).style!.color, accent);
    expect(
      tester.widget<Text>(find.text('Song t1')).style!.color,
      isNot(accent),
    );

    await real(tester, () => h.player.pause());
    await settle(tester);
    expect(tester.widget<EqualizerBars>(bars).playing, isFalse);
  });

  uiTest('rows are pressable', (tester) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);
    expect(
      find.ancestor(of: find.text('Song t1'), matching: find.byType(Pressable)),
      findsOneWidget,
    );
  });

  group('collapsing hero', () {
    Future<String> manySongs(WidgetTester tester) => real(tester, () async {
      final ids = [for (var i = 1; i <= 20; i++) 't$i'];
      for (final t in ids) {
        await h.addTrack(t);
      }
      return h.addPlaylist('Road trip', ids);
    });

    double barTitleOpacity(WidgetTester tester) {
      final title = find.byKey(const Key('playlist.barTitle'));
      if (title.evaluate().isEmpty) return 0;
      return tester
          .widget<Opacity>(
            find.ancestor(of: title, matching: find.byType(Opacity)).first,
          )
          .opacity;
    }

    uiTest('scrolling 300 px pins the title and a Play button in the bar', (
      tester,
    ) async {
      final id = await manySongs(tester);
      await pumpPage(tester, id);
      expect(barTitleOpacity(tester), 0);
      expect(find.byKey(const Key('playlist.barPlay')), findsNothing);
      final bar = tester.getRect(find.byKey(const Key('playlist.topBar')));
      final playBefore = tester.getRect(find.byKey(const Key('playlist.play')));
      expect(playBefore.top, greaterThan(bar.bottom));

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await settle(tester);

      expect(barTitleOpacity(tester), 1);
      expect(
        tester.widget<Text>(find.byKey(const Key('playlist.barTitle'))).data,
        'Road trip',
      );
      final pinned = tester.getRect(find.byKey(const Key('playlist.barPlay')));
      expect(pinned.center.dy, inInclusiveRange(bar.top, bar.bottom));
      // A working Play button.
      await tester.tap(find.byKey(const Key('playlist.barPlay')));
      await flush(tester);
      expect(h.player.state.sourcePlaylistId, id);
      expect(h.player.state.index, 0);
      await real(tester, () => h.player.pause());
    });

    void scrollTo(WidgetTester tester, double offset) => tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(offset);

    uiTest('the title stays hidden in the bar until 60 % collapse', (
      tester,
    ) async {
      final id = await manySongs(tester);
      await pumpPage(tester, id);
      const range = playlistHeroCollapseRange;
      scrollTo(tester, range * 0.55);
      await settle(tester);
      expect(barTitleOpacity(tester), 0);

      scrollTo(tester, range * 0.8);
      await settle(tester);
      expect(barTitleOpacity(tester), closeTo(0.5, 0.01));
    });

    uiTest('the cover shrinks and fades as the hero collapses', (tester) async {
      final id = await manySongs(tester);
      await pumpPage(tester, id);
      final cover = find.byKey(const Key('playlist.cover'));
      final before = tester.getSize(cover);
      scrollTo(tester, playlistHeroCollapseRange * 0.3);
      await settle(tester);
      expect(tester.getSize(cover).width, lessThan(before.width));
      final fade = tester.widget<Opacity>(
        find.ancestor(of: cover, matching: find.byType(Opacity)).first,
      );
      expect(fade.opacity, lessThan(1));
    });

    Future<String> coveredPlaylist(WidgetTester tester) =>
        real(tester, () async {
          await h.addTrack('t1');
          final id = await h.addPlaylist('Road trip', ['t1']);
          await (h.db.update(h.db.playlists)..where((p) => p.id.equals(id)))
              .write(const PlaylistsCompanion(coverRef: Value('cover.jpg')));
          return id;
        });

    List<Override> paletteOverrides(CoverPalette palette) => [
      artCacheProvider.overrideWithValue(
        ArtCache(Directory('/nonexistent/songies-art')),
      ),
      artPaletteProvider.overrideWith(
        (ref, art) async => art == 'cover.jpg' ? palette : null,
      ),
    ];

    LinearGradient heroGradient(WidgetTester tester) {
      final hero = tester.widget<DecoratedBox>(
        find.byKey(const Key('playlist.heroBackground')),
      );
      return (hero.decoration as BoxDecoration).gradient! as LinearGradient;
    }

    SongiesColors themeColors(WidgetTester tester) =>
        Theme.of(tester.element(find.byType(PlaylistPage)))
            .extension<SongiesColors>()!;

    uiTest('the hero is a gradient from the cover\'s dominant colour', (
      tester,
    ) async {
      const palette = CoverPalette(
        dominant: Color(0xFF335577),
        vibrant: Color(0xFFE02060),
        muted: Color(0xFF404040),
      );
      final id = await coveredPlaylist(tester);
      await pumpPage(tester, id, extraOverrides: paletteOverrides(palette));
      final gradient = heroGradient(tester);
      final colors = themeColors(tester);
      expect(gradient.begin, Alignment.topCenter);
      expect(gradient.end, Alignment.bottomCenter);
      expect(gradient.colors, [
        playlistHeroTop(palette.dominant, colors),
        colors.background,
      ]);
      // A dark cover colour that already keeps the text readable is used
      // as it is.
      expect(
        playlistHeroTop(const Color(0xFF102030), colors),
        const Color(0xFF102030),
      );
    });

    uiTest('a near-white cover still leaves the hero text readable', (
      tester,
    ) async {
      const palette = CoverPalette(
        dominant: Color(0xFFF6F4EE),
        vibrant: Color(0xFFE02060),
        muted: Color(0xFFDDDDDD),
      );
      final id = await real(tester, () async {
        final ids = [for (var i = 1; i <= 20; i++) 't$i'];
        for (final t in ids) {
          await h.addTrack(t);
        }
        final id = await h.addPlaylist('Road trip', ids);
        await (h.db.update(h.db.playlists)..where((p) => p.id.equals(id)))
            .write(const PlaylistsCompanion(coverRef: Value('cover.jpg')));
        return id;
      });
      await pumpPage(tester, id, extraOverrides: paletteOverrides(palette));
      final top = heroGradient(tester).colors.first;
      final colors = themeColors(tester);
      Color colorOf(String text) =>
          tester.widget<Text>(find.text(text)).style!.color!;
      expect(
        contrastRatio(colorOf('Road trip'), top),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(colorOf('Local playlist'), top),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(colorOf('20 songs'), top),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrastRatio(colors.text, top), greaterThanOrEqualTo(4.5));

      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(300);
      await settle(tester);
      final bar = tester.widget<Text>(
        find.byKey(const Key('playlist.barTitle')),
      );
      expect(contrastRatio(bar.style!.color!, top), greaterThanOrEqualTo(4.5));
    });

    uiTest('large text (1.3x) fits a two-line title on a 400 px phone', (
      tester,
    ) async {
      final id = await real(tester, () async {
        await h.db
            .into(h.db.tracks)
            .insert(trackRow(id: 'y1', source: 'yt', ytVideoId: 'vy1'));
        final id = await h.addPlaylist(
          'A very long YouTube playlist name that wraps',
          ['y1'],
        );
        await (h.db.update(
          h.db.playlists,
        )..where((p) => p.id.equals(id))).write(
          const PlaylistsCompanion(
            source: Value('yt'),
            ytPlaylistUrl: Value('https://music.youtube.com/playlist?list=PLx'),
          ),
        );
        return id;
      });
      await pumpPage(
        tester,
        id,
        size: const Size(400, 800),
        media: (m) => m.copyWith(textScaler: const TextScaler.linear(1.3)),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('1 song'), findsOneWidget);
      expect(find.text('0 min'), findsOneWidget);
    });

    uiTest('keeps clear of landscape side insets', (tester) async {
      final id = await threeSongs(tester);
      await pumpPage(
        tester,
        id,
        size: const Size(900, 500),
        media: (m) => m.copyWith(
          padding: const EdgeInsets.only(left: 48, right: 48),
          viewPadding: const EdgeInsets.only(left: 48, right: 48),
        ),
      );
      expect(tester.takeException(), isNull);
      for (final f in [
        find.byKey(const Key('playlist.play')),
        find.byTooltip('More'),
        find.byKey(const Key('playlist.shuffle')),
        find.byKey(const Key('playlist.cover')),
        find.text('3:20').first,
        find.byIcon(Icons.drag_handle).first,
        find.text('1'),
      ]) {
        final r = tester.getRect(f);
        expect(r.left, greaterThanOrEqualTo(48), reason: '$f');
        expect(r.right, lessThanOrEqualTo(900 - 48), reason: '$f');
      }
    });

    uiTest('a 400 px phone fits every hero action without overflow', (
      tester,
    ) async {
      final id = await real(tester, () async {
        await h.db
            .into(h.db.tracks)
            .insert(trackRow(id: 'y1', source: 'yt', ytVideoId: 'vy1'));
        final id = await h.addPlaylist('A long YouTube mix name', ['y1']);
        await (h.db.update(
          h.db.playlists,
        )..where((p) => p.id.equals(id))).write(
          const PlaylistsCompanion(
            source: Value('yt'),
            ytPlaylistUrl: Value('https://music.youtube.com/playlist?list=PLx'),
          ),
        );
        return id;
      });
      await pumpPage(tester, id, size: const Size(400, 800));
      expect(tester.takeException(), isNull);
      for (final f in [
        find.byKey(const Key('playlist.play')),
        find.byKey(const Key('playlist.shuffle')),
        find.byTooltip('More').first,
        find.text('Sync with YouTube'),
        find.byType(DownloadToggle),
      ]) {
        expect(f, findsOneWidget);
        final r = tester.getRect(f);
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(400));
      }
    });
  });

  group('download switch', () {
    for (final (width, label) in [
      (800.0, true),
      (400.0, true),
      (360.0, false),
    ]) {
      uiTest('Download is right after Shuffle in a $width px page', (
        tester,
      ) async {
        final id = await real(tester, () async {
          await h.db
              .into(h.db.tracks)
              .insert(trackRow(id: 'y1', source: 'yt', ytVideoId: 'vy1'));
          return h.addPlaylist('Mine', ['y1']);
        });
        await pumpPage(tester, id, size: Size(width, 800));
        expect(tester.takeException(), isNull);
        final shuffle = tester.getRect(
          find.byKey(const Key('playlist.shuffle')),
        );
        final download = tester.getRect(find.byType(DownloadToggle));
        expect(download.center.dy, closeTo(shuffle.center.dy, 1));
        expect(
          download.left,
          inInclusiveRange(shuffle.right, shuffle.right + 8),
        );
        expect(
          tester.getRect(find.byTooltip('More').first).right,
          lessThanOrEqualTo(width),
        );
        // Play all loses its label rather than showing a cut one.
        expect(find.text('Play all'), label ? findsOneWidget : findsNothing);
        await tester.tap(find.byKey(const Key('playlist.play')));
        await flush(tester);
        expect(h.player.state.current?.id, 'y1');
      });
    }

    uiTest('a Songies playlist with YouTube songs offers Download, not '
        'Sync', (tester) async {
      final id = await real(tester, () async {
        await h.db
            .into(h.db.tracks)
            .insert(trackRow(id: 'y1', source: 'yt', ytVideoId: 'vy1'));
        return h.addPlaylist('Mine', ['y1']);
      });
      await pumpPage(tester, id);
      expect(find.byType(DownloadToggle), findsOneWidget);
      expect(find.text('Sync with YouTube'), findsNothing);
    });

    uiTest('a playlist of only local files has no Download', (tester) async {
      final id = await real(tester, () async {
        await h.db.into(h.db.tracks).insert(trackRow(id: 'l1'));
        return h.addPlaylist('Files', ['l1']);
      });
      await pumpPage(tester, id);
      expect(find.byType(DownloadToggle), findsNothing);
    });
  });

  group('skeleton rows', () {
    uiTest('a failing entries stream shows a message, not a shimmer', (
      tester,
    ) async {
      final id = await real(tester, () => h.addPlaylist('Broken', []));
      await pumpPage(
        tester,
        id,
        extraOverrides: [
          playlistTracksProvider.overrideWith(
            (ref, _) => Stream<List<PlaylistTrack>>.error(StateError('db')),
          ),
        ],
      );
      // settle() returned: nothing is animating forever.
      expect(find.byType(Shimmer), findsNothing);
      expect(find.text("Couldn't load this playlist"), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    uiTest('an error clears a pending import', (tester) async {
      final id = await real(tester, () => h.addPlaylist('Broken', []));
      final errors = StreamController<List<PlaylistTrack>>()..add(const []);
      addTearDown(errors.close);
      await pumpPage(
        tester,
        id,
        extraOverrides: [
          playlistTracksProvider.overrideWith((ref, _) => errors.stream),
        ],
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PlaylistPage)),
      );
      container.read(pendingImportsProvider.notifier).add(id);
      await tester.pump();
      errors.addError(StateError('db'));
      await flush(tester);
      await settle(tester);
      expect(container.read(pendingImportsProvider), isEmpty);
      expect(find.byType(Shimmer), findsNothing);
    });

    uiTest('an import that brought no entries ends in the empty state', (
      tester,
    ) async {
      final id = await real(tester, () => h.addPlaylist('All unavailable', []));
      // Opened by the import dialog with the id already pending.
      await pumpPage(
        tester,
        id,
        extraOverrides: [
          pendingImportsProvider.overrideWith(() => _SeededPending({id})),
        ],
      );
      expect(find.byType(Shimmer), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(find.text('Add songs to get started'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PlaylistPage)),
      );
      expect(container.read(pendingImportsProvider), isEmpty);
    });

    uiTest('leaving the page clears its pending import', (tester) async {
      final id = await real(tester, () => h.addPlaylist('Importing', []));
      await pumpPage(tester, id);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PlaylistPage)),
      );
      container.read(pendingImportsProvider.notifier).add(id);
      await tester.pump();
      GoRouter.of(tester.element(find.byType(PlaylistPage))).go('/library');
      await flush(tester);
      await settle(tester);
      expect(find.text('Library stub'), findsOneWidget);
      expect(container.read(pendingImportsProvider), isEmpty);
    });

    uiTest('show while an import is pending and the entries are empty', (
      tester,
    ) async {
      final id = await real(tester, () => h.addPlaylist('Importing', []));
      await pumpPage(tester, id);
      expect(find.byKey(const Key('playlist.skeleton')), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PlaylistPage)),
      );
      container.read(pendingImportsProvider.notifier).add(id);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const Key('playlist.skeleton')), findsNWidgets(8));
      expect(find.text('Add songs to get started'), findsNothing);

      // The entries arrive: rows replace the skeletons, and it is no longer
      // pending.
      // Written from the test clock and pumped along (from the real clock it
      // would wait on database work queued on the test clock).
      final write = h.addTrack('t1').then((_) => h.repo.addTracks(id, ['t1']));
      // The shimmer loops until the rows arrive, so let them arrive first.
      await flush(tester);
      await write;
      await flush(tester);
      await settle(tester);
      expect(find.byKey(const Key('playlist.skeleton')), findsNothing);
      expect(find.text('Song t1'), findsOneWidget);
      expect(container.read(pendingImportsProvider), isEmpty);
    });
  });

  group('menus (SON-46)', () {
    final sheet = find.byKey(const Key('menu.sheet'));
    final card = find.byKey(const Key('menu.card'));
    Finder inMenu(Finder menu, String text) =>
        find.descendant(of: menu, matching: find.text(text));

    uiTest('phone: ⋯ is a sheet with the playlist at its top, all of it on '
        'screen', (tester) async {
      final id = await threeSongs(tester);
      await pumpPage(tester, id, size: const Size(360, 640));
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      expect(inMenu(sheet, 'Road trip'), findsOneWidget);
      expect(inMenu(sheet, '3 songs · 10 min'), findsOneWidget);
      expect(inMenu(sheet, 'Add songs'), findsOneWidget);
      expect(inMenu(sheet, 'Change cover'), findsOneWidget);
      expect(
        tester.getRect(inMenu(sheet, 'Delete')).bottom,
        lessThanOrEqualTo(640),
      );
      expect(tester.takeException(), isNull);
    });

    uiTest('phone, large text: the menus fit', (tester) async {
      final id = await threeSongs(tester);
      await pumpPage(
        tester,
        id,
        size: const Size(360, 640),
        media: (m) => m.copyWith(textScaler: const TextScaler.linear(1.3)),
      );
      for (final button in [
        find.byTooltip('More'),
        find.byKey(const Key('playlist.sort')),
      ]) {
        await tester.tap(button);
        await settle(tester);
        expect(sheet, findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tapAt(const Offset(5, 5));
        await settle(tester);
      }
    });

    uiTest('desktop: ⋯ and Sort are cards at their buttons', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final id = await threeSongs(tester);
        await pumpPage(tester, id, size: const Size(1000, 800));
        for (final button in [
          find.byTooltip('More'),
          find.byKey(const Key('playlist.sort')),
        ]) {
          final at = tester.getRect(button);
          await tester.tap(button);
          await settle(tester);
          final menu = tester.getRect(card);
          expect(sheet, findsNothing);
          expect(menu.top, closeTo(at.bottom, 1));
          expect(menu.right, lessThanOrEqualTo(1000 - 8));
          await tester.tapAt(const Offset(5, 795));
          await settle(tester);
          expect(card, findsNothing);
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    uiTest('Sort marks the sort and direction in use', (tester) async {
      final id = await threeSongs(tester);
      await real(
        tester,
        () =>
            SettingsRepository(h.db)
                .setString('$kPlaylistSortPrefix$id', 'title:desc'),
      );
      await pumpPage(tester, id);
      await tester.tap(find.byKey(const Key('playlist.sort')));
      await settle(tester);
      final check = find.byIcon(Icons.check_rounded);
      expect(check, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('playlist.sort.title')),
          matching: check,
        ),
        findsOneWidget,
      );
      bool selected(String name) => tester
          .widget<MenuTile>(find.byKey(Key('playlist.sort.$name')))
          .selected;
      expect(selected('descending'), isTrue);
      expect(selected('ascending'), isFalse);
    });
  });

  group('search, sort and Add to queue (SON-7)', () {
    /// Charlie (300 s), Alpha (100 s), Bravo (200 s), in that order.
    Future<String> mixed(WidgetTester tester) => real(tester, () async {
      await h.addTrack('c', title: 'Charlie', durationMs: 300000);
      await h.addTrack(
        'a',
        title: 'Alpha',
        artist: 'Beyoncé',
        durationMs: 100000,
      );
      await h.addTrack('b', title: 'Bravo', durationMs: 200000);
      return h.addPlaylist('Mix', ['c', 'a', 'b']);
    });

    List<String?> titles(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(
        find.descendant(
          of: find.byKey(const Key('playlist.panel')),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Text &&
                const {'Alpha', 'Bravo', 'Charlie'}.contains(w.data),
          ),
        ),
      ))
        t.data,
    ];

    final handles = find.byIcon(Icons.drag_handle);
    final search = find.byKey(const Key('playlist.search'));

    Future<void> sortBy(WidgetTester tester, PlaylistSort sort) async {
      await tester.tap(find.byKey(const Key('playlist.sort')));
      await settle(tester);
      await tester.tap(find.byKey(Key('playlist.sort.${sort.name}')));
      await settle(tester);
    }

    uiTest('the rows sit on a raised panel', (tester) async {
      final id = await mixed(tester);
      await pumpPage(tester, id);
      expect(find.byKey(const Key('playlist.panel')), findsOneWidget);
      expect(titles(tester), ['Charlie', 'Alpha', 'Bravo']);
    });

    uiTest('search shows the matching rows, without drag handles, and the X '
        'brings every row back', (tester) async {
      final id = await mixed(tester);
      await pumpPage(tester, id);
      expect(handles, findsNWidgets(3));

      await tester.enterText(search, 'beyonce');
      await settle(tester);
      expect(titles(tester), ['Alpha']);
      expect(handles, findsNothing);
      // The chips still count the whole playlist.
      expect(find.text('3 songs'), findsOneWidget);

      await tester.enterText(search, 'zzz');
      await settle(tester);
      expect(find.text("No songs match 'zzz'"), findsOneWidget);

      await tester.tap(find.byKey(const Key('playlist.search.clear')));
      await settle(tester);
      expect(titles(tester), ['Charlie', 'Alpha', 'Bravo']);
      expect(handles, findsNWidgets(3));
    });

    uiTest('tapping a found row plays the found rows from it', (tester) async {
      final id = await mixed(tester);
      await pumpPage(tester, id);
      await tester.enterText(search, 'o'); // Bravo, and Alpha by Beyoncé
      await settle(tester);
      expect(titles(tester), ['Alpha', 'Bravo']);
      await tester.tap(find.text('Bravo'));
      await flush(tester);
      expect([for (final t in h.player.state.queue) t.id], ['a', 'b']);
      expect(h.player.state.index, 1);
      await real(tester, () => h.player.pause());
    });

    uiTest('sorting by Title or Duration reorders the rows, is kept for the '
        'playlist, and Default brings the drag handles back', (tester) async {
      final id = await mixed(tester);
      await pumpPage(tester, id);

      await sortBy(tester, PlaylistSort.title);
      expect(titles(tester), ['Alpha', 'Bravo', 'Charlie']);
      expect(handles, findsNothing);
      final stored = await real(
        tester,
        () =>
            SettingsRepository(h.db)
                .watchString('$kPlaylistSortPrefix$id')
                .first,
      );
      expect(stored, 'title');

      await sortBy(tester, PlaylistSort.duration);
      expect(titles(tester), ['Alpha', 'Bravo', 'Charlie']);

      await sortBy(tester, PlaylistSort.added);
      expect(titles(tester), ['Charlie', 'Alpha', 'Bravo']);
      expect(handles, findsNWidgets(3));
      // The playlist's own order never changed.
      expect(await order(tester, id), ['c', 'a', 'b']);
    });

    uiTest('Descending turns the order around, is kept, and Default goes back '
        'to the order added (SON-48)', (tester) async {
      Future<void> direction(String name) async {
        await tester.tap(find.byKey(const Key('playlist.sort')));
        await settle(tester);
        await tester.tap(find.byKey(Key('playlist.sort.$name')));
        await settle(tester);
      }

      final id = await mixed(tester);
      await pumpPage(tester, id);
      await sortBy(tester, PlaylistSort.title);
      await direction('descending');
      expect(titles(tester), ['Charlie', 'Bravo', 'Alpha']);
      final stored = await real(
        tester,
        () =>
            SettingsRepository(h.db)
                .watchString('$kPlaylistSortPrefix$id')
                .first,
      );
      expect(stored, 'title:desc');

      // Another sort keeps the direction.
      await sortBy(tester, PlaylistSort.duration);
      expect(titles(tester), ['Charlie', 'Bravo', 'Alpha']);
      await direction('ascending');
      expect(titles(tester), ['Alpha', 'Bravo', 'Charlie']);

      await direction('descending');
      await sortBy(tester, PlaylistSort.added);
      expect(titles(tester), ['Charlie', 'Alpha', 'Bravo']);
      expect(handles, findsNWidgets(3));

      // Newest first: shown turned around, so no dragging.
      await direction('descending');
      expect(titles(tester), ['Bravo', 'Alpha', 'Charlie']);
      expect(handles, findsNothing);
      expect(await order(tester, id), ['c', 'a', 'b']);
    });

    uiTest('a kept sort shows when the page opens again', (tester) async {
      final id = await mixed(tester);
      await real(
        tester,
        () =>
            SettingsRepository(h.db)
                .setString('$kPlaylistSortPrefix$id', 'duration'),
      );
      await pumpPage(tester, id);
      expect(titles(tester), ['Alpha', 'Bravo', 'Charlie']);
    });

    uiTest('Play all plays in the sorted order', (tester) async {
      final id = await mixed(tester);
      await pumpPage(tester, id);
      await sortBy(tester, PlaylistSort.duration);
      await tester.tap(find.byKey(const Key('playlist.play')));
      await flush(tester);
      expect([for (final t in h.player.state.queue) t.id], ['a', 'b', 'c']);
      expect(h.player.state.index, 0);
      await real(tester, () => h.player.pause());
    });

    uiTest('Add to queue queues the whole playlist in its sorted order', (
      tester,
    ) async {
      final id = await mixed(tester);
      await pumpPage(tester, id);
      await sortBy(tester, PlaylistSort.title);
      await tester.tap(find.byKey(const Key('playlist.queueAll')));
      await flush(tester);
      expect(find.text('Added 3 songs to queue'), findsOneWidget);
      expect([for (final t in h.player.state.queue) t.id], ['a', 'b', 'c']);
      // Queued, not started.
      expect(h.player.state.playing, isFalse);
    });

    uiTest('swipe-removing a row while sorted removes that row', (
      tester,
    ) async {
      final id = await mixed(tester);
      await pumpPage(tester, id);
      await sortBy(tester, PlaylistSort.title);
      await tester.drag(find.text('Bravo'), const Offset(-700, 0));
      await settle(tester);
      expect(await order(tester, id), ['c', 'a']);
      expect(titles(tester), ['Alpha', 'Charlie']);
    });

    uiTest('a wide page has search in the actions row; a phone gives it a '
        'row of its own', (tester) async {
      final id = await mixed(tester);
      await pumpPage(tester, id);
      final play = tester.getRect(find.byKey(const Key('playlist.play')));
      expect(tester.getRect(search).center.dy, closeTo(play.center.dy, 2));
      expect(find.text('Add to queue'), findsOneWidget);

      await pumpPage(tester, id, size: const Size(400, 800));
      expect(tester.takeException(), isNull);
      final phonePlay = tester.getRect(find.byKey(const Key('playlist.play')));
      expect(tester.getRect(search).top, greaterThan(phonePlay.bottom));
      // Add to queue is an icon there.
      expect(find.byTooltip('Add to queue'), findsOneWidget);
      expect(find.text('Play all'), findsOneWidget);
    });

    uiTest('on desktop the search is as tall as the buttons beside it, also '
        'with its X showing', (tester) async {
      final id = await mixed(tester);
      // Desktop makes the buttons compact.
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpPage(tester, id);
        void sameLine() {
          final queue = tester.getRect(
            find.byKey(const Key('playlist.queueAll')),
          );
          final field = tester.getRect(search);
          expect(field.height, 32);
          expect(field.top, closeTo(queue.top, 0.5));
          expect(field.bottom, closeTo(queue.bottom, 0.5));
        }

        sameLine();
        await tester.enterText(search, 'Al');
        await tester.pump();
        expect(find.byKey(const Key('playlist.search.clear')), findsOneWidget);
        expect(tester.takeException(), isNull);
        sameLine();
      } finally {
        // Flutter checks it is back before the test's tear-downs run.
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  uiTest('a 300 character title stays on one line without overflow', (
    tester,
  ) async {
    final long = 'x' * 300;
    final id = await real(tester, () async {
      await h.addTrack('t1', title: long, artist: 'y' * 300);
      return h.addPlaylist('P', ['t1']);
    });
    await pumpPage(tester, id, size: const Size(360, 800));

    expect(tester.takeException(), isNull);
    final title = tester.widget<Text>(find.text(long));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);
  });

  uiTest('Favorites has a star, and no Rename or Delete', (tester) async {
    await real(tester, () async {
      await h.addTrack('t1');
      final f = FavoritesRepository(h.db, h.stamp);
      await f.ensureFavorites();
      await f.star('t1');
    });
    await pumpPage(tester, kFavoritesPlaylistId);
    expect(
      find.descendant(
        of: find.byKey(const Key('playlist.cover')),
        matching: find.byIcon(Icons.star_rounded),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Add songs'), findsOneWidget);
  });

  uiTest('an ordinary playlist still has Rename and Delete', (tester) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);
    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
  });

  uiTest('rename changes the name; an empty name cannot be saved', (
    tester,
  ) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);

    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    await tester.tap(find.text('Rename'));
    await settle(tester);

    final nameField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(nameField, '');
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Save');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(nameField, ' Holiday ');
    await tester.pump();
    await tester.tap(save);
    await settle(tester);

    expect(find.text('Holiday'), findsOneWidget);
    expect(find.text('Road trip'), findsNothing);
  });

  uiTest('delete asks first, then removes the playlist', (tester) async {
    final id = await threeSongs(tester);
    await pumpPage(tester, id);

    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    await tester.tap(find.text('Delete'));
    await settle(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(
      await real(tester, () => h.repo.watchPlaylists().first),
      hasLength(1),
    );

    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    await tester.tap(find.text('Delete'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);

    expect(await real(tester, () => h.repo.watchPlaylists().first), isEmpty);
    expect(find.text('Library stub'), findsOneWidget);
  });

  uiTest('an empty playlist offers Add songs', (tester) async {
    final id = await real(tester, () async {
      return h.addPlaylist('Empty', []);
    });
    await pumpPage(tester, id);

    expect(find.text('0 songs'), findsOneWidget);
    expect(find.text('Add songs to get started'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Add songs'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Add songs'));
    await settle(tester);
    expect(find.byType(AddSongsSheet), findsOneWidget);
  });

  group('AddSongsSheet', () {
    uiTest('adds the selected songs to the playlist', (tester) async {
      final id = await real(tester, () async {
        await h.addTrack('t1', title: 'Alpha');
        await h.addTrack('t2', title: 'Bravo');
        await h.addTrack('t3', title: 'Charlie');
        return h.addPlaylist('P', ['t1']);
      });
      await pumpPage(tester, id);

      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      await tester.tap(find.text('Add songs'));
      await settle(tester);

      final none = find.widgetWithText(FilledButton, 'Add (0)');
      expect(tester.widget<FilledButton>(none).onPressed, isNull);
      await tester.tap(find.text('Charlie'));
      await tester.tap(find.text('Bravo'));
      await tester.pump();
      expect(find.widgetWithText(FilledButton, 'Add (2)'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Add (2)'));
      await settle(tester);

      expect(find.byType(AddSongsSheet), findsNothing);
      expect(await order(tester, id), ['t1', 't3', 't2']);
    });

    uiTest('searching narrows the list and keeps the selection', (
      tester,
    ) async {
      final id = await real(tester, () async {
        await h.addTrack('t1', title: 'Alpha', artist: 'Beyonce');
        await h.addTrack('t2', title: 'Bravo');
        return h.addPlaylist('P', []);
      });
      await pumpPage(tester, id);

      await tester.tap(find.widgetWithText(FilledButton, 'Add songs'));
      await settle(tester);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Bravo'), findsOneWidget);

      await tester.tap(find.text('Bravo'));
      await tester.enterText(
        find.descendant(
          of: find.byType(AddSongsSheet),
          matching: find.byType(TextField),
        ),
        'beyonce',
      );
      await settle(tester);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Bravo'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Add (1)'), findsOneWidget);
    });
  });
}

/// Pending imports that start with [initial].
class _SeededPending extends PendingImports {
  _SeededPending(this.initial);

  final Set<String> initial;

  @override
  Set<String> build() => initial;
}

/// Stores nothing; answers every put with [ref] (null: undecodable).
class _FixedArtCache extends ArtCache {
  _FixedArtCache(this.ref) : super(Directory('/nonexistent/songies-art'));

  final String? ref;
  bool squareCropped = false;

  @override
  Future<String?> put(Uint8List imageBytes, {bool squareCrop = false}) async {
    squareCropped = squareCrop;
    return ref;
  }
}
