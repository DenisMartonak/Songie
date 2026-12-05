import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/ui/mini_player/mini_window.dart';
import 'package:songies/ui/shell/window_controls.dart';

/// Records the calls and, given a [tester], resizes its window as they say.
class FakeMiniWindow implements MiniWindow {
  FakeMiniWindow([this.tester]);

  final WidgetTester? tester;
  final calls = <String>[];
  bool fails = false;

  /// When set, [enter] waits for it.
  Completer<void>? gate;
  Size? _before;

  @override
  Future<void> enter(Size size) async {
    calls.add('enter ${size.width.toInt()}x${size.height.toInt()}');
    await gate?.future;
    if (fails) throw StateError('no mini window here');
    _before = tester?.view.physicalSize;
    tester?.view.physicalSize = size;
  }

  @override
  Future<void> leave() async {
    calls.add('leave');
    if (_before case final size?) tester?.view.physicalSize = size;
  }

  @override
  Future<void> startDragging() async => calls.add('drag');
}

/// The title bar's window, recording [close].
class FakeWindowControls implements WindowControls {
  int closed = 0;

  @override
  Future<void> close() async => closed++;
  @override
  Future<void> minimize() async {}
  @override
  Future<void> maximizeOrRestore() async {}
  @override
  Future<bool> isMaximized() async => false;
  @override
  Stream<bool> get maximizedChanges => const Stream.empty();
  @override
  Future<void> setFullScreen(bool on) async {}
  @override
  Stream<bool> get fullScreenChanges => const Stream.empty();
}
