import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/providers.dart';
import 'package:songies/router.dart';
import 'package:songies/theme/app_theme.dart';
import 'package:songies/theme/theme_spec.dart';
import 'package:songies/ui/island/island_host.dart';
import 'package:songies/ui/shell/sidebar.dart';

import '../../helpers/fake_lyrics_service.dart';
import '../../helpers/ui_harness.dart';

void main() {
  late UiHarness h;
  setUp(() async => h = await UiHarness.create());
  tearDown(() => h.dispose());

  uiTest('+ in the sidebar creates a playlist, which then shows there', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...h.overrides,
          lyricsServiceProvider.overrideWithValue(FakeLyricsService()),
          hasCustomTitleBarProvider.overrideWithValue(false),
        ],
        child: MaterialApp.router(
          theme: buildThemeData(ThemeSpec.builtInDefault),
          routerConfig: buildRouter(),
          builder: (_, c) => IslandHost(child: c!),
        ),
      ),
    );
    await settle(tester);
    final row = find.descendant(
      of: find.byType(Sidebar),
      matching: find.text('Road songs'),
    );
    expect(row, findsNothing);

    await tester.tap(find.byKey(const Key('sidebar.newPlaylist')));
    await settle(tester);
    final dialog = find.byType(AlertDialog);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      'Road songs',
    );
    await settle(tester);
    await tester.tap(find.descendant(of: dialog, matching: find.text('Save')));
    await settle(tester);
    expect(dialog, findsNothing);
    expect(row, findsOneWidget);
  });
}
