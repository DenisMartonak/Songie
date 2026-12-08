import 'package:flutter_test/flutter_test.dart';
import 'package:songies/player/crossfade.dart';

void main() {
  const s = Duration(seconds: 1);

  group('fadeLength', () {
    test('is the setting when both songs are long', () {
      expect(fadeLength(5, s * 200, s * 200), s * 5);
    });

    test('is at most a third of either song', () {
      final f = fadeLength(12, s * 20, s * 180)!;
      expect(f.inMilliseconds, closeTo(6667, 1));
      expect(fadeLength(12, s * 180, s * 21), s * 7);
    });

    test('is none when off, the next length is unknown, or under 1 s', () {
      expect(fadeLength(0, s * 200, s * 200), isNull);
      expect(fadeLength(5, s * 200, null), isNull);
      expect(fadeLength(5, s * 2, s * 200), isNull);
    });
  });

  group('fadeGains', () {
    test('starts on the outgoing song and ends on the incoming one', () {
      final a = fadeGains(0);
      expect(a.outgoing, closeTo(1, 1e-9));
      expect(a.incoming, closeTo(0, 1e-9));
      final b = fadeGains(1);
      expect(b.outgoing, closeTo(0, 1e-9));
      expect(b.incoming, closeTo(1, 1e-9));
    });

    test('is equal-power halfway, and clamps outside 0..1', () {
      final m = fadeGains(0.5);
      expect(m.outgoing, closeTo(0.70711, 1e-4));
      expect(m.incoming, closeTo(0.70711, 1e-4));
      expect(fadeGains(-1).outgoing, closeTo(1, 1e-9));
      expect(fadeGains(2).incoming, closeTo(1, 1e-9));
    });
  });

  test('the stored setting: off unless a number of seconds, at most 12', () {
    expect(crossfadeSecondsFrom(null), 0);
    expect(crossfadeSecondsFrom('junk'), 0);
    expect(crossfadeSecondsFrom('0'), 0);
    expect(crossfadeSecondsFrom('7'), 7);
    expect(crossfadeSecondsFrom('40'), 12);
    expect(crossfadeSecondsFrom('-3'), 0);
  });
}
