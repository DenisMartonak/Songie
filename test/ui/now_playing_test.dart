import 'dart:async';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/core/result.dart';
import 'package:songies/data/database.dart';
import 'package:songies/innertube/ytm_models.dart';
import 'package:songies/player/player_service.dart';
import 'package:songies/theme/app_theme.dart';
import 'package:songies/theme/theme_spec.dart';
import 'package:songies/ui/now_playing/now_playing_header.dart';
import 'package:songies/ui/now_playing/now_playing_page.dart';
import 'package:songies/ui/now_playing/now_playing_queue.dart';
import 'package:songies/ui/lyrics/lyrics_view.dart';

import '../helpers/test_db.dart';
import '../helpers/ui_harness.dart';

void main() {
  late UiHarness h;

  setUp(() async => h = await UiHarness.create());
  tearDown(() => h.dispose());

  /// Starts at a stub page and, if [open], pushes Now Playing over it.
  Future<GoRouter> pumpApp(
    WidgetTester tester, {
    Size size = const Size(400, 800),
    ThemeSpec theme = ThemeSpec.builtInDefault,
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Seeded before anything is mounted: writes while the app is live would
    // wait on stream updates that the fake clock never runs.
    await real(tester, () async {
      await h.addTrack('t1', title: 'Song one', artist: 'Artist one');
      await h.addTrack('t2', title: 'Song two');
      await h.addTrack('t3', title: 'Song three');
    });
    await tester.pumpWidget(
      h.app(
        theme: theme,
        disableAnimations: disableAnimations,
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('Shell stub')),
          ),
          GoRoute(path: '/now-playing', pageBuilder: nowPlayingPage),
          GoRoute(
            path: '/ytm/artist/:id',
            builder: (_, s) =>
                Scaffold(body: Text('artist ${s.pathParameters['id']}')),
          ),
        ],
      ),
    );
    final router = GoRouter.of(tester.element(find.text('Shell stub')));
    router.push('/now-playing');
    await settle(tester);
    return router;
  }

  /// Queues the three seeded songs; the first one is playing.
  Future<void> playThree(WidgetTester tester) async {
    final tracks = await real(
      tester,
      () => (h.db.select(
        h.db.tracks,
      )..orderBy([(t) => OrderingTerm.asc(t.id)])).get(),
    );
    await real(tester, () => h.player.playQueue(tracks));
    await settle(tester);
  }

  SongiesColors colors(WidgetTester tester) =>
      Theme.of(tester.element(find.byType(NowPlayingPage)))
          .extension<SongiesColors>()!;

  Icon icon(WidgetTester tester, IconData data) =>
      tester.widget<Icon>(find.byIcon(data));

  List<String> queueIds() => [for (final t in h.player.state.queue) t.id];

  group('content', () {
    uiTest('shows title, artist and the play/pause circle', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      expect(find.text('Song one'), findsWidgets);
      expect(find.text('Artist one'), findsOneWidget);

      final circle = find.byKey(const Key('nowPlaying.playPause'));
      expect(tester.getSize(circle), const Size(64, 64));
      expect(find.byTooltip('Pause'), findsOneWidget);

      await tester.tap(circle);
      await settle(tester);
      expect(h.player.state.playing, isFalse);
      expect(find.byTooltip('Play'), findsOneWidget);
    });

    uiTest('tapping the artist opens the artist page', (tester) async {
      final yt = await real(tester, () async {
        await h.db
            .into(h.db.tracks)
            .insert(
              trackRow(
                id: 'y1',
                source: 'yt',
                ytVideoId: 'v1',
                title: 'Yt',
                artist: 'Yt artist',
              ),
            );
        return (h.db.select(
          h.db.tracks,
        )..where((t) => t.id.equals('y1'))).getSingle();
      });
      h.ytm.radioAnswer = const Ok(
        YtmRadio(
          [],
          null,
          current: YtmSong(
            videoId: 'v1',
            title: 'Yt',
            artists: [YtmArtistRef(browseId: 'UCyt', name: 'Yt artist')],
            durationMs: 1000,
          ),
        ),
      );
      await pumpApp(tester);
      await real(tester, () => h.player.playQueue([yt]));
      await settle(tester);
      await tester.tap(find.text('Yt artist'));
      await settle(tester);
      expect(find.text('artist UCyt'), findsOneWidget);
    });

    uiTest('a downloaded YouTube song shows download_done', (tester) async {
      final yt = await real(tester, () async {
        await h.db
            .into(h.db.tracks)
            .insert(
              trackRow(id: 'y1', source: 'yt', ytVideoId: 'v1', title: 'Yt'),
            );
        await h.db
            .into(h.db.localFiles)
            .insert(
              LocalFilesCompanion.insert(
                trackId: 'y1',
                path: '/yt/v1.webm',
                state: 'done',
                bytes: 1,
                mtimeMs: 0,
              ),
            );
        return (h.db.select(
          h.db.tracks,
        )..where((t) => t.id.equals('y1'))).getSingle();
      });
      await pumpApp(tester);
      await playThree(tester);
      // A local song (t1) has no download mark.
      expect(find.byIcon(Icons.download_done), findsNothing);

      await real(tester, () => h.player.playQueue([yt]));
      await settle(tester);
      expect(find.byIcon(Icons.download_done), findsOneWidget);
    });

    uiTest('on a phone the art is at most 360 square', (tester) async {
      await pumpApp(tester, size: const Size(700, 1400));
      await playThree(tester);
      final size = tester.getSize(find.byKey(const Key('nowPlaying.art')));
      expect(size.width, lessThanOrEqualTo(360));
      expect(size.width, size.height);
    });

    uiTest('on desktop the art is at most 560 square', (tester) async {
      await pumpApp(tester, size: const Size(2400, 1400));
      await playThree(tester);
      final size = tester.getSize(find.byKey(const Key('nowPlaying.art')));
      expect(size.width, greaterThan(360));
      expect(size.width, lessThanOrEqualTo(560));
      expect(size.width, size.height);
    });

    uiTest('next and previous move through the queue', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      await tester.tap(find.byKey(const Key('nowPlaying.next')));
      await settle(tester);
      expect(h.player.state.index, 1);
      await tester.tap(find.byKey(const Key('nowPlaying.previous')));
      await settle(tester);
      expect(h.player.state.index, 0);
    });

    uiTest('shows elapsed and remaining time', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      h.backend.setPosition(const Duration(seconds: 84));
      await settle(tester);
      expect(find.text('1:24'), findsOneWidget);
      expect(find.text('-1:56'), findsOneWidget);
    });

    uiTest('says so when nothing is playing', (tester) async {
      await pumpApp(tester);
      expect(find.text('Nothing playing'), findsOneWidget);
    });
  });

  group('controls', () {
    uiTest('shuffle turns on and takes the accent colour', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      final accent = colors(tester).accent;
      expect(icon(tester, Icons.shuffle_rounded).color, isNot(accent));

      await tester.tap(find.byKey(const Key('nowPlaying.shuffle')));
      await settle(tester);
      expect(h.player.state.shuffle, isTrue);
      expect(icon(tester, Icons.shuffle_rounded).color, accent);

      await tester.tap(find.byKey(const Key('nowPlaying.shuffle')));
      await settle(tester);
      expect(h.player.state.shuffle, isFalse);
      expect(icon(tester, Icons.shuffle_rounded).color, isNot(accent));
    });

    uiTest('repeat cycles off, all, one with matching icons', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      final accent = colors(tester).accent;
      final repeat = find.byKey(const Key('nowPlaying.repeat'));

      expect(h.player.state.repeat, RepeatMode.off);
      expect(icon(tester, Icons.repeat_rounded).color, isNot(accent));

      await tester.tap(repeat);
      await settle(tester);
      expect(h.player.state.repeat, RepeatMode.all);
      expect(icon(tester, Icons.repeat_rounded).color, accent);

      await tester.tap(repeat);
      await settle(tester);
      expect(h.player.state.repeat, RepeatMode.one);
      expect(find.byIcon(Icons.repeat_rounded), findsNothing);
      expect(icon(tester, Icons.repeat_one_rounded).color, accent);

      await tester.tap(repeat);
      await settle(tester);
      expect(h.player.state.repeat, RepeatMode.off);
      expect(icon(tester, Icons.repeat_rounded).color, isNot(accent));
    });

    uiTest('the scrubber seeks to half the duration at 50 %', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      h.backend.clearCalls();

      await tester.tap(find.byKey(const Key('nowPlaying.scrubber')));
      await settle(tester);

      final seeks = [
        for (final c in h.backend.calls)
          if (c.startsWith('seek:')) int.parse(c.substring('seek:'.length)),
      ];
      expect(seeks, hasLength(1));
      expect(seeks.single, closeTo(100000, 1000));
    });

    uiTest('the scrubber track still seeks (its band skips the artist line)', (
      tester,
    ) async {
      await pumpApp(tester);
      await playThree(tester);
      h.backend.clearCalls();
      final box = tester.getRect(find.byKey(const Key('nowPlaying.scrubber')));

      // Off the band's top the track still seeks.
      await tester.tapAt(box.center + Offset(-box.width / 4, 0));
      await settle(tester);
      expect(h.backend.calls.where((c) => c.startsWith('seek:')), hasLength(1));
    });

    uiTest('a tap on the lower edge of the artist line does not seek', (
      tester,
    ) async {
      await pumpApp(tester);
      await playThree(tester);
      h.backend.clearCalls();
      final artist = tester.getRect(find.text('Artist one'));
      await tester.tapAt(artist.bottomLeft + const Offset(8, -2));
      await settle(tester);
      expect(h.backend.calls.where((c) => c.startsWith('seek:')), isEmpty);
    });

    uiTest('dragging the scrubber previews the time, then seeks', (
      tester,
    ) async {
      await pumpApp(tester);
      await playThree(tester);
      h.backend.clearCalls();

      final slider = find.byKey(const Key('nowPlaying.scrubber'));
      final rect = tester.getRect(slider);
      final gesture = await tester.startGesture(
        Offset(rect.left + 1, rect.center.dy),
      );
      await gesture.moveTo(rect.center);
      await tester.pump();
      expect(find.text('1:40'), findsOneWidget);
      // Nothing is sent until the finger lifts.
      expect(h.backend.calls.where((c) => c.startsWith('seek:')), isEmpty);

      await gesture.up();
      await settle(tester);
      final seeks = [
        for (final c in h.backend.calls)
          if (c.startsWith('seek:')) int.parse(c.substring('seek:'.length)),
      ];
      expect(seeks.single, closeTo(100000, 3000));
    });
  });

  group('background', () {
    uiTest('is the blurred artwork when blurNowPlaying is on', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      expect(find.byType(ImageFiltered), findsOneWidget);
    });

    uiTest('is a glow gradient, with no blur, when it is off', (tester) async {
      await pumpApp(
        tester,
        theme: ThemeSpec.builtInDefault.copyWith(blurNowPlaying: false),
      );
      await playThree(tester);
      expect(find.byType(ImageFiltered), findsNothing);
      expect(find.byKey(const Key('nowPlaying.glow')), findsOneWidget);
    });
  });

  group('queue', () {
    // Reduced motion keeps the playing row's equalizer bars still, so the
    // tests can wait for everything else to settle.
    Future<void> openQueue(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('nowPlaying.tab.queue')));
      await settle(tester);
    }

    uiTest('lists the queue in playing order', (tester) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await openQueue(tester);
      expect(find.text('Song one'), findsWidgets);
      expect(find.text('Song two'), findsOneWidget);
      expect(find.text('Song three'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Song two')).dy,
        lessThan(tester.getTopLeft(find.text('Song three')).dy),
      );
    });

    uiTest('tapping a row plays it', (tester) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await openQueue(tester);
      await tester.tap(find.text('Song three'));
      await settle(tester);
      expect(h.player.state.index, 2);
    });

    uiTest('dragging a handle reorders through PlayerService.move', (
      tester,
    ) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await openQueue(tester);
      expect(queueIds(), ['t1', 't2', 't3']);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('queue.handle.1'))),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await gesture.up();
      await settle(tester);
      expect(queueIds(), ['t1', 't3', 't2']);
      // The playing track kept playing; its index followed it.
      expect(h.player.state.current?.id, 't1');
    });

    uiTest('swiping a row away removes it', (tester) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await openQueue(tester);

      await tester.drag(find.text('Song two'), const Offset(-600, 0));
      await settle(tester);
      expect(queueIds(), ['t1', 't3']);
      expect(find.text('Song two'), findsNothing);
    });

    uiTest('the playing song has no drag handle', (tester) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await openQueue(tester);
      expect(find.byKey(const Key('queue.handle.0')), findsNothing);
      expect(find.byKey(const Key('queue.handle.1')), findsOneWidget);
    });

    uiTest('shows the playing song first and hides songs already played', (
      tester,
    ) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await openQueue(tester);
      expect(find.byKey(const Key('queue.row.0')), findsOneWidget);
      await tester.tap(find.text('Song two'));
      await settle(tester);
      expect(h.player.state.index, 1);
      expect(find.byKey(const Key('queue.row.0')), findsNothing);
      expect(find.text('Next up'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const Key('queue.row.1'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('queue.row.2'))).dy),
      );
    });

    group('queued songs apart from the playlist (SON-47)', () {
      final clear = find.byKey(const Key('queue.clear'));
      double y(WidgetTester tester, String text) =>
          tester.getTopLeft(find.text(text)).dy;

      /// The playlist Mix (t1 playing, t2, t3) with q1 and q2 queued.
      Future<void> playWithQueue(WidgetTester tester) async {
        await playThree(tester);
        // Written from the test clock and pumped along: from the real one it
        // would wait on database work queued on the test clock.
        Future<(String, Map<String, Track>)> seed() async {
          await h.addTrack('q1', title: 'Queued one');
          await h.addTrack('q2', title: 'Queued two');
          final id = await h.addPlaylist('Mix', ['t1', 't2', 't3']);
          final rows = await h.db.select(h.db.tracks).get();
          return (id, {for (final t in rows) t.id: t});
        }

        (String, Map<String, Track>)? seeded;
        unawaited(seed().then((v) => seeded = v));
        for (var i = 0; i < 50 && seeded == null; i++) {
          await flush(tester);
        }
        final (id, all) = seeded!;
        await real(tester, () async {
          await h.player.playQueue([
            for (final t in ['t1', 't2', 't3']) all[t]!,
          ], sourcePlaylistId: id);
          await h.player.addToQueue([all['q1']!, all['q2']!]);
        });
        await settle(tester);
        await openQueue(tester);
      }

      Future<void> dragHandle(WidgetTester tester, int row, double dy) async {
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(Key('queue.handle.$row'))),
        );
        await tester.pump(const Duration(milliseconds: 50));
        for (var i = 0; i < 10; i++) {
          await gesture.moveBy(Offset(0, dy / 10));
          await tester.pump(const Duration(milliseconds: 20));
        }
        await gesture.up();
        await settle(tester);
      }

      uiTest('two sections, the playlist named', (tester) async {
        await pumpApp(tester, disableAnimations: true);
        await playWithQueue(tester);
        expect(queueIds(), ['t1', 'q1', 'q2', 't2', 't3']);
        final order = [
          for (final text in [
            'Next in queue',
            'Queued one',
            'Queued two',
            'Next from: Mix',
            'Song two',
            'Song three',
          ])
            y(tester, text),
        ];
        expect(order, [...order]..sort());
      });

      uiTest('without queued songs: one section, nothing to clear', (
        tester,
      ) async {
        await pumpApp(tester, disableAnimations: true);
        await playThree(tester);
        await openQueue(tester);
        expect(find.text('Next in queue'), findsNothing);
        expect(clear, findsNothing);
      });

      uiTest('Clear queue leaves the playlist; Undo brings the songs back', (
        tester,
      ) async {
        await pumpApp(tester, disableAnimations: true);
        await playWithQueue(tester);
        await tester.tap(clear);
        await settle(tester);
        expect(queueIds(), ['t1', 't2', 't3']);
        expect(h.player.state.current?.id, 't1');
        expect(h.player.state.playing, isTrue);
        expect(find.text('Next in queue'), findsNothing);
        expect(find.text('Next from: Mix'), findsOneWidget);

        await tester.tap(find.text('Undo'));
        await settle(tester);
        expect(queueIds(), ['t1', 'q1', 'q2', 't2', 't3']);
        expect(h.player.state.queuedAhead, 2);
      });

      uiTest('swiping a row of the second section removes that song', (
        tester,
      ) async {
        await pumpApp(tester, disableAnimations: true);
        await playWithQueue(tester);
        await tester.drag(find.text('Song two'), const Offset(-600, 0));
        await settle(tester);
        expect(queueIds(), ['t1', 'q1', 'q2', 't3']);
      });

      uiTest('a queued song dragged below the label joins the playlist', (
        tester,
      ) async {
        await pumpApp(tester, disableAnimations: true);
        await playWithQueue(tester);
        // Past the label, not past Song two.
        await dragHandle(tester, 2, 36);
        expect(queueIds(), ['t1', 'q1', 'q2', 't2', 't3']);
        expect(h.player.state.queuedAhead, 1);
        expect(
          y(tester, 'Queued two'),
          greaterThan(y(tester, 'Next from: Mix')),
        );
      });

      uiTest('a playlist song dragged above the label joins the queue', (
        tester,
      ) async {
        await pumpApp(tester, disableAnimations: true);
        await playWithQueue(tester);
        await dragHandle(
          tester,
          4,
          y(tester, 'Queued one') - y(tester, 'Song three'),
        );
        expect(queueIds(), ['t1', 't3', 'q1', 'q2', 't2']);
        expect(h.player.state.queuedAhead, 3);
      });
    });

    uiTest('a position tick does not rebuild the list', (tester) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await openQueue(tester);

      final before = tester.widget(find.byType(SliverReorderableList));
      h.backend.setPosition(const Duration(seconds: 5));
      await flush(tester);
      expect(h.player.state.position, const Duration(seconds: 5));
      expect(tester.widget(find.byType(SliverReorderableList)), same(before));
    });

    uiTest('swiping a row away while the position ticks does not throw', (
      tester,
    ) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await openQueue(tester);

      final swipe = await tester.startGesture(
        tester.getCenter(find.text('Song two')),
      );
      for (var i = 0; i < 6; i++) {
        await swipe.moveBy(const Offset(-100, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await swipe.up();
      // The row slides out and is dismissed while the player ticks.
      for (var i = 1; i <= 6; i++) {
        h.backend.setPosition(Duration(seconds: i));
        await flush(tester);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(queueIds(), ['t1', 't3']);
      expect(find.text('Song two'), findsNothing);
    });
  });

  group('tabs on a phone', () {
    final pages = find.byKey(const Key('nowPlaying.pages'));
    double? page(WidgetTester tester) =>
        tester.widget<PageView>(pages).controller!.page;

    uiTest('swiping moves between Now playing, Lyrics and Queue', (
      tester,
    ) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      expect(page(tester), 0);

      for (final (dx, expected) in [(-300.0, 1), (-300.0, 2), (300.0, 1)]) {
        await tester.fling(pages, Offset(dx, 0), 1000);
        await settle(tester);
        expect(page(tester), expected);
      }
      expect(find.byType(LyricsView), findsOneWidget);

      await tester.fling(pages, const Offset(300, 0), 1000);
      await settle(tester);
      expect(page(tester), 0);
      expect(
        find.byKey(const Key('nowPlaying.scrubber')).hitTestable(),
        findsOneWidget,
      );
    });

    uiTest('tapping a tab slides to it', (tester) async {
      await pumpApp(tester, disableAnimations: true);
      await playThree(tester);
      await tester.tap(find.byKey(const Key('nowPlaying.tab.queue')));
      await settle(tester);
      expect(page(tester), 2);
      expect(find.byType(NowPlayingQueue), findsOneWidget);
    });

    uiTest('a tap on Queue slides past Lyrics without selecting it', (
      tester,
    ) async {
      await pumpApp(tester);
      await playThree(tester);
      await tester.tap(find.byKey(const Key('nowPlaying.tab.queue')));
      // Mid-slide, past the Lyrics page.
      await tester.pump(const Duration(milliseconds: 150));
      final selected = tester.widget<NowPlayingTabs>(
        find.byType(NowPlayingTabs),
      );
      expect(selected.selected, NowPlayingTab.queue);
      // The playing row's bars never settle with motion on.
      await tester.pump(const Duration(seconds: 1));
      expect(page(tester), 2);
    });
  });

  group('closing', () {
    uiTest('on a phone it is a full-screen page', (tester) async {
      await pumpApp(tester);
      // The page below is covered and not painted.
      expect(find.text('Shell stub'), findsNothing);
      expect(find.byType(NowPlayingPage), findsOneWidget);
    });

    uiTest('on a phone, swiping down closes it', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      await tester.fling(
        find.byKey(const Key('nowPlaying.art')),
        const Offset(0, 300),
        1500,
      );
      await settle(tester);
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(find.text('Shell stub'), findsOneWidget);
    });

    uiTest('on a phone, a short drag down does not close it', (tester) async {
      await pumpApp(tester);
      await playThree(tester);
      await tester.drag(
        find.byKey(const Key('nowPlaying.art')),
        const Offset(0, 40),
      );
      await settle(tester);
      expect(find.byType(NowPlayingPage), findsOneWidget);
    });

    uiTest('on a phone, the chevron closes it', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const Key('nowPlaying.close')));
      await settle(tester);
      expect(find.byType(NowPlayingPage), findsNothing);
    });

    uiTest('on desktop it fills the window (SON-11)', (tester) async {
      await pumpApp(tester, size: const Size(1280, 800));
      await playThree(tester);
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(find.text('Shell stub'), findsNothing);
      final panel = tester.getRect(find.byKey(const Key('nowPlaying.panel')));
      expect(panel, const Rect.fromLTWH(0, 0, 1280, 800));
    });

    uiTest('on desktop, the X closes it', (tester) async {
      await pumpApp(tester, size: const Size(1280, 800));
      await tester.tap(find.byKey(const Key('nowPlaying.close')));
      await settle(tester);
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(find.text('Shell stub'), findsOneWidget);
    });

    uiTest('on desktop, swiping the panel down closes it', (tester) async {
      await pumpApp(tester, size: const Size(1280, 800));
      await playThree(tester);
      await tester.fling(
        find.byKey(const Key('nowPlaying.art')),
        const Offset(0, 300),
        1500,
      );
      await settle(tester);
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(find.text('Shell stub'), findsOneWidget);
    });
  });
}
