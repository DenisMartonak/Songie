import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../providers.dart';
import '../../remote/remote_controller.dart' show kRemoteUnknownSource;
import '../../theme/app_theme.dart';
import '../island/island_controller.dart';
import '../island/island_host.dart';
import '../motion/equalizer_bars.dart';
import '../motion/pressable.dart';
import '../../room/room_protocol.dart' show RoomRole;
import '../room/room_button.dart' show roomGuestRoleProvider;
import '../room/room_face.dart';
import '../widgets/artwork.dart';
import '../widgets/song_menu.dart';
import '../widgets/favorite_star.dart';

/// What plays next: the playing song at the top, then the songs the user
/// queued ("Next in queue", with Clear queue), then the rest of what was
/// played ("Next from" its playlist). Both are one reorderable list, so a
/// song can be dragged from one to the other. Drag a handle to move a song
/// (the row lifts with a shadow), swipe a row away to remove it, tap one to
/// play it, long-press or right-click one for the song menu. The playing row
/// shows [EqualizerBars]. Songs that already played are not shown.
class NowPlayingQueue extends ConsumerWidget {
  const NowPlayingQueue({super.key});

  static const double rowHeight = 56;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    // Only the queue and the playing index: watching the whole state would
    // rebuild the list on every position tick, which can rebuild a swiped-away
    // row before the queue update that removes it arrives.
    final queue =
        ref.watch(playerViewStateProvider.select((s) => s.value?.queue)) ??
        const <Track>[];
    // In a room: who added each entry (rows rebuild when a tag changes).
    final addedBy =
        ref.watch(playerViewStateProvider.select((s) => s.value?.addedBy)) ??
        const <String?>[];
    final playingIndex = ref.watch(
      playerViewStateProvider.select((s) => s.value?.index ?? -1),
    );
    final playing = ref.watch(
      playerViewStateProvider.select((s) => s.value?.playing ?? false),
    );
    if (queue.isEmpty) {
      return Center(
        child: Text(
          'The queue is empty',
          style: TextStyle(color: colors.mutedText),
        ),
      );
    }
    final player = ref.read(playerViewProvider);
    // A room's guest jumps, reorders and removes only with Full control.
    final role = ref.watch(roomGuestRoleProvider);
    final edit = role == null || role == RoomRole.full;
    final keys = _slotKeys(queue);
    final bottom = MediaQuery.paddingOf(context).bottom;
    // Upcoming rows start after the playing one; row i is queue[first + i].
    final first = playingIndex < 0 ? 0 : playingIndex + 1;
    final upcoming = queue.length - first;
    final queued = ref
        .watch(playerViewStateProvider.select((s) => s.value?.queuedAhead ?? 0))
        .clamp(0, upcoming);
    final sourceId = ref.watch(
      playerViewStateProvider.select((s) => s.value?.sourcePlaylistId),
    );
    final source = sourceId == null
        ? null
        : ref.watch(
            playlistsProvider.select(
              (lists) =>
                  lists.value?.where((p) => p.id == sourceId).firstOrNull?.name,
            ),
          );
    final restLabel = source == null ? 'Next up' : 'Next from: $source';
    // With songs in both sections, the second one's label is an item of the
    // list (at [queued]); it can't be dragged, but songs can go past it.
    final split = queued > 0 && queued < upcoming;
    int queueIndex(int item) =>
        first + (split && item > queued ? item - 1 : item);
    void reorder(int from, int to) {
      if (!split) {
        player.move(queueIndex(from), first + to);
        return;
      }
      // Where the label is once the dragged row is out of the list.
      final label = from < queued ? queued - 1 : queued;
      final joins = to <= label;
      player.move(
        queueIndex(from),
        first + (joins ? to : to - 1),
        queued: joins,
      );
    }

    return CustomScrollView(
      slivers: [
        if (playingIndex >= 0) ...[
          const SliverToBoxAdapter(child: _SectionLabel('Now playing')),
          SliverToBoxAdapter(
            child: _QueueRow(
              index: playingIndex,
              track: queue[playingIndex],
              addedBy: addedBy.elementAtOrNull(playingIndex),
              current: true,
              playing: playing,
              onTap: edit ? () => player.playAt(playingIndex) : null,
              menu: _menu(context, ref, queue[playingIndex]),
            ),
          ),
        ],
        if (upcoming > 0) ...[
          SliverToBoxAdapter(
            child: queued > 0
                ? _SectionLabel(
                    'Next in queue',
                    action: edit
                        ? TextButton(
                            key: const Key('queue.clear'),
                            onPressed: () => _clear(
                              context,
                              ref,
                              queue.sublist(first, first + queued),
                            ),
                            child: const Text('Clear queue'),
                          )
                        : null,
                  )
                : _SectionLabel(restLabel),
          ),
          SliverReorderableList(
            itemCount: upcoming + (split ? 1 : 0),
            onReorderItem: reorder,
            proxyDecorator: (child, _, animation) =>
                _LiftedRow(animation: animation, child: child),
            itemBuilder: (context, i) {
              if (split && i == queued) {
                return _SectionLabel(
                  restLabel,
                  key: const ValueKey('queue.rest'),
                );
              }
              final q = queueIndex(i);
              return Dismissible(
                key: keys[q],
                direction: edit
                    ? DismissDirection.endToStart
                    : DismissDirection.none,
                onDismissed: (_) => player.removeAt(q),
                background: Container(
                  color: colors.text.withAlpha(30),
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 24),
                  child: Icon(Icons.delete_outline_rounded, color: colors.text),
                ),
                child: _QueueRow(
                  index: q,
                  dragIndex: edit ? i : null,
                  track: queue[q],
                  addedBy: addedBy.elementAtOrNull(q),
                  current: false,
                  playing: playing,
                  onTap: edit ? () => player.playAt(q) : null,
                  menu: _menu(context, ref, queue[q]),
                ),
              );
            },
          ),
        ],
        SliverToBoxAdapter(child: SizedBox(height: bottom + 16)),
      ],
    );
  }

  /// Clears the songs the user queued ([queued]), with Undo.
  static void _clear(BuildContext context, WidgetRef ref, List<Track> queued) {
    final player = ref.read(playerViewProvider);
    player.clearQueued();
    Islands.of(context).show(
      'Queue cleared',
      kind: IslandKind.success,
      action: IslandAction(
        label: 'Undo',
        onPressed: () => player.addNext(queued),
      ),
    );
  }

  /// The song menu of a row; none for a song this device doesn't have.
  static SongMenuOpeners? _menu(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) => track.source == kRemoteUnknownSource
      ? null
      : songMenuOpeners(context, ref, MenuSong.track(track));

  /// A key per slot that stays with its song when the list is reordered; the
  /// same song queued twice gets distinct keys.
  static List<Key> _slotKeys(List<Track> queue) {
    final seen = <String, int>{};
    return [
      for (final track in queue)
        ValueKey(
          '${track.id}#${seen.update(track.id, (n) => n + 1, ifAbsent: () => 0)}',
        ),
    ];
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {this.action, super.key});

  final String text;

  /// At the end of the line (Clear queue).
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 12, action == null ? 24 : 12, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.mutedText,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.index,
    this.dragIndex,
    required this.track,
    this.addedBy,
    required this.current,
    required this.playing,
    required this.onTap,
    required this.menu,
  });

  /// Position in the queue.
  final int index;

  /// Position in the reorderable list; null for the playing row, which has no
  /// drag handle.
  final int? dragIndex;
  final Track track;

  /// Who put it in the room's queue (see [RoomFaceDot]).
  final String? addedBy;
  final bool current;

  /// Whether playback is running (the playing row's bars move).
  final bool playing;
  final VoidCallback? onTap;

  /// Opens the song menu.
  final SongMenuOpeners? menu;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return Material(
      key: Key('queue.row.$index'),
      type: MaterialType.transparency,
      child: Pressable(
        onTap: onTap,
        onLongPress: menu?.onLongPress,
        onSecondaryTapUp: menu?.onSecondaryTapUp,
        child: SizedBox(
          height: NowPlayingQueue.rowHeight,
          child: Padding(
            padding: const EdgeInsets.only(left: 24),
            child: Row(
              children: [
                Artwork(track.artworkRef, size: 40, seed: track.id),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (current) ...[
                            EqualizerBars(playing: playing, size: 12),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: current ? colors.accent : colors.text,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.text.withAlpha(153),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                RoomFaceDot(addedBy: addedBy, size: 22),
                const SizedBox(width: 8),
                FavoriteStar(song: MenuSong.track(track)),
                if (dragIndex case final dragIndex?)
                  ReorderableDragStartListener(
                    key: Key('queue.handle.$index'),
                    index: dragIndex,
                    child: SizedBox(
                      width: 56,
                      height: NowPlayingQueue.rowHeight,
                      child: Icon(
                        Icons.drag_handle_rounded,
                        color: colors.text.withAlpha(153),
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 56),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The row being dragged: lifted off the list on the surface colour with a
/// shadow that grows as the drag starts.
class _LiftedRow extends StatelessWidget {
  const _LiftedRow({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  /// Elevation once fully lifted.
  static const double _lift = 8;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) => Material(
        key: const Key('queue.lifted'),
        color: colors.surface,
        shadowColor: Colors.black,
        elevation: _lift * Curves.easeOut.transform(animation.value),
        borderRadius: BorderRadius.circular(colors.radius),
        child: child,
      ),
      child: child,
    );
  }
}
