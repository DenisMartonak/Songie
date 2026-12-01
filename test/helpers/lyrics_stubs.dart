import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:songies/lyrics/lyrics_service.dart';
import 'package:songies/providers.dart';

import 'fake_lyrics_service.dart';
import 'fake_network_status.dart';

/// What desktop Now Playing's lyrics column reads (it is built as soon as
/// the page opens, SON-11), for tests that wire providers one by one rather
/// than through UiHarness: no lyrics, the theme's font, no timing nudge.
List<Override> lyricsStubOverrides() => [
  lyricsServiceProvider.overrideWithValue(FakeLyricsService()),
  networkStatusProvider.overrideWithValue(FakeNetworkStatus()),
  lyricsProvider.overrideWith((ref, id) async => const LyricsNone()),
  lyricsFontProvider.overrideWith((ref) => Stream.value(null)),
  lyricsOffsetProvider.overrideWith((ref, id) => Stream.value(Duration.zero)),
];
