import 'package:flutter_test/flutter_test.dart';
import 'package:songies/ui/motion/frame_clock.dart';

void main() {
  testWidgets('ticks 30 times a second, only while someone listens', (
    tester,
  ) async {
    final clock = FrameClock();
    addTearDown(clock.dispose);
    expect(clock.running, isFalse);

    final ticks = <String>[];
    void a() => ticks.add('a');
    void b() => ticks.add('b');
    clock
      ..addListener(a)
      ..addListener(b);
    expect(clock.running, isTrue);

    // Both hear the same tick, so they share a frame.
    await tester.pump(FrameClock.frame);
    expect(ticks, ['a', 'b']);
    await tester.pump(const Duration(seconds: 1));
    expect(ticks.length, inInclusiveRange(60, 62));

    clock.removeListener(a);
    expect(clock.running, isTrue);
    clock.removeListener(b);
    expect(clock.running, isFalse);
  });
}
