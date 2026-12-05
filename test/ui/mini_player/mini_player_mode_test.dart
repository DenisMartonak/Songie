import 'dart:async';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/providers.dart';
import 'package:songies/ui/mini_player/mini_player_mode.dart';
import 'package:songies/ui/mini_player/mini_window.dart';

import '../../helpers/fake_mini_window.dart';
import '../../helpers/ui_harness.dart';

void main() {
  test('an unknown or missing style is Cover', () {
    expect(MiniPlayerStyle.parse(null), MiniPlayerStyle.cover);
    expect(MiniPlayerStyle.parse('tile'), MiniPlayerStyle.cover);
    expect(MiniPlayerStyle.parse('bar'), MiniPlayerStyle.bar);
  });

  group('position', () {
    const size = Size(240, 240);
    const main = Rect.fromLTWH(0, 0, 1920, 1040);
    const left = Rect.fromLTWH(-1280, 0, 1280, 1024);
    Offset at(Offset? last, [List<Rect> screens = const [main, left]]) =>
        miniWindowPosition(
          size: size,
          last: last,
          screens: screens,
          primary: main,
        );
    const corner = Offset(1920 - 240 - 16, 1040 - 240 - 16);

    test('the first time: bottom right', () => expect(at(null), corner));

    test('then where it was, on any screen', () {
      expect(at(const Offset(5, 7)), const Offset(5, 7));
      expect(at(const Offset(-900, 100)), const Offset(-900, 100));
    });

    test('bottom right again when that screen is gone', () {
      expect(at(const Offset(-900, 100), const [main]), corner);
      expect(at(const Offset(1900, 100)), corner);
    });

    test('reads what was stored, if readable', () {
      expect(
        parseMiniWindowPosition('-900.5,100.0'),
        const Offset(-900.5, 100),
      );
      for (final bad in [null, '', '1', 'a,b', '1,2,3', 'NaN,1']) {
        expect(parseMiniWindowPosition(bad), isNull);
      }
    });
  });

  group('mode', () {
    late UiHarness h;
    late FakeMiniWindow window;
    setUp(() async {
      h = await UiHarness.create();
      window = FakeMiniWindow();
    });
    tearDown(() => h.dispose());

    Future<ProviderContainer> make({
      bool desktop = true,
      bool playing = true,
    }) async {
      final c = ProviderContainer(
        overrides: [
          ...h.overrides,
          miniWindowProvider.overrideWithValue(window),
          hasCustomTitleBarProvider.overrideWithValue(desktop),
        ],
      );
      addTearDown(c.dispose);
      if (playing) {
        await h.addTrack('t1');
        await h.player.playQueue(await h.db.select(h.db.tracks).get());
      }
      return c;
    }

    test("opens at the style's size and closes", () async {
      final c = await make();
      final mode = c.read(miniPlayerOpenProvider.notifier);
      await mode.open();
      expect(c.read(miniPlayerOpenProvider), isTrue);
      await mode.close();
      expect(c.read(miniPlayerOpenProvider), isFalse);

      await SettingsRepository(h.db).setString(kMiniPlayerStyle, 'bar');
      await mode.toggle();
      expect(window.calls, ['enter 240x240', 'leave', 'enter 360x64']);
    });

    test('needs a song and a desktop window', () async {
      var c = await make(playing: false);
      await c.read(miniPlayerOpenProvider.notifier).open();
      c = await make(desktop: false);
      await c.read(miniPlayerOpenProvider.notifier).open();
      expect(c.read(miniPlayerOpenProvider), isFalse);
      expect(window.calls, isEmpty);
    });

    test('a window that will not shrink is given back', () async {
      window.fails = true;
      final c = await make();
      final mode = c.read(miniPlayerOpenProvider.notifier);
      await mode.open();
      expect(c.read(miniPlayerOpenProvider), isFalse);
      expect(window.calls, ['enter 240x240', 'leave']);
      // And it can be tried again.
      window.fails = false;
      await mode.open();
      expect(c.read(miniPlayerOpenProvider), isTrue);
    });

    test('closing while it opens waits its turn', () async {
      final gate = window.gate = Completer<void>();
      final c = await make();
      final mode = c.read(miniPlayerOpenProvider.notifier);
      unawaited(mode.toggle());
      final closed = mode.toggle();
      await pumpEventQueue();
      expect(window.calls, ['enter 240x240']);
      gate.complete();
      await closed;
      expect(window.calls, ['enter 240x240', 'leave']);
      expect(c.read(miniPlayerOpenProvider), isFalse);
    });
  });
}
