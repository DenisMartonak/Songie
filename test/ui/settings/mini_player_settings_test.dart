import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:songies/data/settings_repository.dart';
import 'package:songies/providers.dart';
import 'package:songies/ui/mini_player/mini_window.dart';
import 'package:songies/ui/settings/mini_player_settings.dart';

import '../../helpers/ui_harness.dart';

void main() {
  late UiHarness h;
  setUp(() async => h = await UiHarness.create());
  tearDown(() => h.dispose());

  final picker = find.byKey(const Key('settings.miniPlayer'));

  Future<void> pump(WidgetTester tester, {required bool desktop}) async {
    await tester.pumpWidget(
      h.app(
        initialLocation: '/',
        extraOverrides: [hasCustomTitleBarProvider.overrideWithValue(desktop)],
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: MiniPlayerSetting()),
          ),
        ],
      ),
    );
    await settle(tester);
  }

  uiTest('Cover at first; Slim bar is stored', (tester) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, desktop: true);
    Set<MiniPlayerStyle> selected() =>
        tester.widget<SegmentedButton<MiniPlayerStyle>>(picker).selected;
    expect(selected(), {MiniPlayerStyle.cover});

    await tester.tap(find.text('Slim bar'));
    await settle(tester);
    expect(selected(), {MiniPlayerStyle.bar});
    await real(tester, () async {
      expect(await SettingsRepository(h.db).getString(kMiniPlayerStyle), 'bar');
    });
  });

  uiTest('hidden where there is no mini player window', (tester) async {
    await pump(tester, desktop: false);
    expect(picker, findsNothing);
  });
}
