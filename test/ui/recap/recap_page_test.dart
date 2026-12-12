import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:songies/core/result.dart';
import 'package:songies/data/database.dart';
import 'package:songies/player/audio_backend.dart';
import 'package:songies/player/track_resolver.dart';
import 'package:songies/providers.dart';
import 'package:songies/recap/recap_cards.dart';
import 'package:songies/recap/recap_music.dart';
import 'package:songies/recap/recap_providers.dart';
import 'package:songies/ui/recap/recap_banner.dart';
import 'package:songies/ui/recap/recap_card_view.dart';
import 'package:songies/ui/recap/recap_page.dart';

import '../../helpers/fake_audio_backend.dart';
import '../../helpers/ui_harness.dart';

class _Files extends TrackResolver {
  @override
  Future<Result<AudioSourceRef>> resolve(Track t) async =>
      Ok(FileSource('/music/${t.id}'));
}

void main() {
  late UiHarness h;
  late Directory dir;
  late List<FakeAudioBackend> engines;
  late StreamController<void> quiet;

  setUp(() async {
    h = await UiHarness.create()
      ..now = () => DateTime(2026, 12, 12, 20);
    dir = Directory.systemTemp.createTempSync('recap_page');
    engines = [];
    quiet = StreamController.broadcast();
  });
  tearDown(() async {
    await quiet.close();
    await h.dispose();
    dir.deleteSync(recursive: true);
  });

  /// Six songs, the first heard most, from October 29 on.
  Future<void> seed({int songs = 6}) async {
    var n = 0;
    for (var i = 1; i <= songs; i++) {
      await h.addTrack('t$i', title: 'Song $i', artist: 'Artist $i');
      for (var play = 0; play <= songs - i; play++) {
        n++;
        await h.db
            .into(h.db.listens)
            .insert(
              ListensCompanion.insert(
                id: 'l$n',
                clock: '${'$n'.padLeft(13, '0')}-00000-dev',
                originDevice: 'dev',
                localSeq: n,
                trackId: 't$i',
                startedAt: DateTime(2026, 10, 29 + n, 12).toUtc(),
                heardMs: 600000,
                counted: true,
                mainArtist: 'Artist $i',
                titleSnapshot: 'Song $i',
                artistSnapshot: 'Artist $i',
                artworkRef: const Value(null),
              ),
            );
      }
    }
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(400, 800),
    bool music = true,
    bool disableAnimations = false,
    bool open = true,
    bool inRoom = false,
    int songs = 6,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await real(tester, () => seed(songs: songs));
    await tester.pumpWidget(
      h.app(
        initialLocation: '/',
        disableAnimations: disableAnimations,
        extraOverrides: [
          recapQuietProvider.overrideWithValue(() => [quiet.stream]),
          if (inRoom) inRoomProvider.overrideWithValue(true),
          if (music)
            recapMusicProvider.overrideWithValue(
              () => RecapMusic(
                player: h.player,
                resolver: _Files(),
                trackById: h.repo.trackById,
                fetch: (_, _, {cancelled}) async => false,
                dir: Directory(p.join(dir.path, 'recap')),
                engine: () {
                  final e = FakeAudioBackend();
                  engines.add(e);
                  return e;
                },
                fade: const Duration(milliseconds: 100),
              ),
            ),
        ],
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) =>
                const Scaffold(body: Column(children: [RecapBanner()])),
          ),
          GoRoute(path: recapLocation, pageBuilder: recapPage),
        ],
      ),
    );
    await flush(tester);
    if (!open) return;
    await tester.tap(find.byKey(const Key('recap.banner')));
    await flush(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await flush(tester);
  }

  RecapCardKind card(WidgetTester tester) =>
      tester.widgetList<RecapCardView>(find.byType(RecapCardView)).last.kind;

  String? playing() {
    for (final e in engines) {
      if (e.current.playing) return e.sources.last;
    }
    return null;
  }

  Future<void> tapRight(WidgetTester tester) async {
    await tester.tapAt(const Offset(350, 500));
    await flush(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  uiTest('cards move on by themselves, and the last one stays', (tester) async {
    await pump(tester);
    for (final kind in RecapCardKind.values) {
      expect(card(tester), kind);
      await tester.pump(RecapPage.cardTime);
      await flush(tester);
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(card(tester), RecapCardKind.summary);
    expect(tester.takeException(), isNull);
  });

  uiTest('each card plays its song; closing ends it', (tester) async {
    await pump(tester);
    expect(playing(), '/music/t2');
    await tapRight(tester);
    expect(card(tester), RecapCardKind.minutes);
    expect(playing(), '/music/t3');
    await tester.tap(find.byKey(const Key('recap.close')));
    await flush(tester);
    await tester.pump(const Duration(seconds: 1));
    await flush(tester);
    expect(find.byType(RecapPage), findsNothing);
    expect(playing(), isNull);
  });

  uiTest('taps go on and back, not past the ends', (tester) async {
    await pump(tester);
    await tester.tapAt(const Offset(40, 500));
    await flush(tester);
    expect(card(tester), RecapCardKind.intro);
    await tapRight(tester);
    expect(card(tester), RecapCardKind.minutes);
    await tester.tapAt(const Offset(40, 500));
    await flush(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(card(tester), RecapCardKind.intro);
    for (var i = 0; i < 10; i++) {
      await tapRight(tester);
    }
    expect(card(tester), RecapCardKind.summary);
  });

  uiTest('the arrow keys and Space move, Esc closes', (tester) async {
    await pump(tester, size: const Size(1280, 800));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 400));
    expect(card(tester), RecapCardKind.variety);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 400));
    expect(card(tester), RecapCardKind.minutes);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await flush(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RecapPage), findsNothing);
  });

  uiTest('holding keeps the card', (tester) async {
    await pump(tester);
    final finger = await tester.startGesture(const Offset(350, 500));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 20));
    expect(card(tester), RecapCardKind.intro);
    await finger.up();
    await tester.pump();
    expect(card(tester), RecapCardKind.intro);
    await tester.pump(RecapPage.cardTime);
    await tester.pump(const Duration(milliseconds: 400));
    expect(card(tester), RecapCardKind.minutes);
  });

  uiTest('reduced motion: only taps move the cards', (tester) async {
    await pump(tester, disableAnimations: true);
    await tester.pump(const Duration(seconds: 30));
    expect(card(tester), RecapCardKind.intro);
    await tapRight(tester);
    expect(card(tester), RecapCardKind.minutes);
    // The number is there at once.
    expect(find.text('210'), findsOneWidget);
  });

  uiTest('a call stops it until a tap; hiding the app pauses it', (
    tester,
  ) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await pump(tester);
    quiet.add(null);
    await flush(tester);
    expect(playing(), isNull);
    expect(find.byKey(const Key('recap.stopped')), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(card(tester), RecapCardKind.intro);
    await tapRight(tester);
    expect(find.byKey(const Key('recap.stopped')), findsNothing);
    expect(card(tester), RecapCardKind.intro);
    expect(playing(), '/music/t2');

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await flush(tester);
    expect(playing(), isNull);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await flush(tester);
    expect(playing(), '/music/t2');
    expect(card(tester), RecapCardKind.intro);
  });

  uiTest('it works without music, and can be opened again', (tester) async {
    await pump(tester, music: false);
    expect(find.byKey(const Key('recap.mute')), findsNothing);
    expect(card(tester), RecapCardKind.intro);
    await tester.tap(find.byKey(const Key('recap.close')));
    await flush(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('recap.banner')));
    await flush(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(card(tester), RecapCardKind.intro);
  });

  uiTest("a Listen together room's music is left alone", (tester) async {
    await pump(tester, inRoom: true);
    expect(card(tester), RecapCardKind.intro);
    expect(engines, isEmpty);
  });

  uiTest('every card fits a small window, whatever the year', (tester) async {
    await pump(tester, size: const Size(320, 480), songs: 3);
    for (final _ in RecapCardKind.values) {
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(300, 300));
      await flush(tester);
    }
    expect(card(tester), RecapCardKind.summary);
  });

  group('banner', () {
    final banner = find.byKey(const Key('recap.banner'));

    uiTest('shows from December 6 to 31 only', (tester) async {
      h.now = () => DateTime(2026, 12, 5, 12);
      await pump(tester, open: false);
      expect(banner, findsNothing);
      // The app stays open into the season.
      h.now = () => DateTime(2026, 12, 6, 8);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await flush(tester);
      expect(banner, findsOneWidget);
      expect(find.text('Your 2026 in music'), findsOneWidget);
    });

    uiTest('needs 30 minutes of listening', (tester) async {
      await pump(tester, open: false, songs: 1);
      expect(banner, findsNothing);
    });
  });

  test('minutes in other words', () {
    expect(recapInOtherWords(const Duration(minutes: 119)), isNull);
    expect(
      recapInOtherWords(const Duration(minutes: 150)),
      "That's about 3 hours.",
    );
    expect(
      recapInOtherWords(const Duration(minutes: 4210)),
      "That's about 3 full days.",
    );
    expect(recapNumber(1234567), '1,234,567');
  });
}
