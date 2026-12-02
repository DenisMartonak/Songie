import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:songies/player/player_service.dart';
import 'package:songies/player/repeat_memory.dart';

void main() {
  group('savedRepeat', () {
    test('reads back each mode', () {
      for (final m in RepeatMode.values) {
        expect(savedRepeat(m.name), m);
      }
    });

    test('nothing or junk saved: off', () {
      expect(savedRepeat(null), RepeatMode.off);
      expect(savedRepeat('sometimes'), RepeatMode.off);
    });
  });

  group('rememberRepeat', () {
    late StreamController<RepeatMode> modes;
    late List<String> writes;
    var guest = false;

    setUp(() {
      modes = StreamController<RepeatMode>(sync: true);
      writes = [];
      guest = false;
      rememberRepeat(
        modes.stream,
        initial: RepeatMode.off,
        isGuest: () => guest,
        write: (v) async => writes.add(v),
      );
    });

    test('saves a change, once', () {
      modes
        ..add(RepeatMode.off)
        ..add(RepeatMode.all)
        ..add(RepeatMode.all);
      expect(writes, ['all']);
    });

    test("a room host's mode is not saved, during the room or after it", () {
      guest = true;
      modes.add(RepeatMode.one);
      guest = false;
      modes.add(RepeatMode.one);
      expect(writes, isEmpty);
      modes.add(RepeatMode.off);
      expect(writes, ['off']);
    });
  });
}
