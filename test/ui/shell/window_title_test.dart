import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:songies/player/player_service.dart';
import 'package:songies/ui/shell/window_title.dart';

import '../../discord/fake_discord.dart';

void main() {
  final song = discordTrack(
    't1',
    title: 'Hail to the King',
    artist: 'Avenged Sevenfold',
  );

  group('windowTitle', () {
    test('a playing song: "Songies - <title> by <artist>"', () {
      expect(
        windowTitle(PlayerState(queue: [song], index: 0, playing: true)),
        'Songies - Hail to the King by Avenged Sevenfold',
      );
    });

    test('a song without an artist: only its title', () {
      final bare = discordTrack('t2', title: 'Untitled', artist: '  ');
      expect(
        windowTitle(PlayerState(queue: [bare], index: 0, playing: true)),
        'Songies - Untitled',
      );
    });

    test('nothing playing (empty, stopped or paused): only "Songies"', () {
      expect(windowTitle(null), 'Songies');
      expect(windowTitle(const PlayerState()), 'Songies');
      expect(windowTitle(PlayerState(queue: [song], index: 0)), 'Songies');
    });
  });

  test('WindowTitle sets the title only when it changes', () async {
    final states = StreamController<PlayerState>();
    final set = <String>[];
    final title = WindowTitle(states.stream, (t) async => set.add(t));
    final playing = PlayerState(queue: [song], index: 0, playing: true);
    states
      ..add(const PlayerState())
      ..add(playing)
      // Position ticks: the same song, the same title.
      ..add(playing.copyWith(position: const Duration(seconds: 1)))
      ..add(playing.copyWith(position: const Duration(seconds: 2)))
      ..add(playing.copyWith(playing: false));
    await pumpEventQueue();
    expect(set, ['Songies - Hail to the King by Avenged Sevenfold', 'Songies']);
    await title.dispose();
    await states.close();
  });
}
