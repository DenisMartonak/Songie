import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/log.dart';
import '../../core/result.dart';
import '../../data/database.dart';
import '../../providers.dart';
import '../../room/room_protocol.dart' show RoomOp, roleAllows;
import '../island/island_controller.dart';
import '../island/island_host.dart';
import '../room/room_button.dart' show roomGuestRoleProvider;
import 'song_menu.dart';

/// What shows behind a song row swiped right to queue it.
class QueueSwipeBackground extends StatelessWidget {
  const QueueSwipeBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.primary,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Icon(Icons.queue_music, color: scheme.onPrimary),
    );
  }
}

/// Swiping [child], [song]'s row, to the right adds the song to the queue
/// and springs the row back (SON-49). A YouTube Music song is stored first,
/// as the menu's Add to queue does. A room's guest swipes only what its role
/// lets it queue, and never its local files.
class QueueSwipe extends ConsumerWidget {
  const QueueSwipe({required this.song, required this.child, super.key});

  final MenuSong song;
  final Widget child;

  Future<void> _queue(BuildContext context, WidgetRef ref) async {
    // Read before the first await: the row may be gone after.
    final store = ref.read(ytTrackStoreProvider);
    final player = ref.read(playerViewProvider);
    final islands = Islands.of(context);
    final Track track;
    if (song.track case final known?) {
      track = known;
    } else {
      switch (await store.upsert(song.ytm!)) {
        case Ok(:final value):
          track = value;
        case Err(:final failure):
          AppLog.w('Storing ${song.ytm!.videoId} failed: ${failure.message}');
          islands.show("Couldn't add that song", kind: IslandKind.failure);
          return;
      }
    }
    await player.addNext([track]);
    islands.show(
      'Added to queue',
      kind: IslandKind.success,
      song: track,
      duration: const Duration(seconds: 2),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(roomGuestRoleProvider);
    final allowed =
        role == null ||
        (roleAllows(role, RoomOp.addNext) && song.track?.source != 'local');
    return Dismissible(
      key: const ValueKey('queueSwipe'),
      direction: allowed ? DismissDirection.startToEnd : DismissDirection.none,
      background: const QueueSwipeBackground(),
      confirmDismiss: (_) async {
        // Not awaited: the row springs back at once.
        unawaited(_queue(context, ref));
        return false;
      },
      child: child,
    );
  }
}
