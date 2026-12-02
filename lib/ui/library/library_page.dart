import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/result.dart';
import '../../library/library_repository.dart';
import '../../data/database.dart';
import '../../data/settings_repository.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../motion/motion.dart';
import '../widgets/app_menu.dart';
import '../widgets/name_dialog.dart';
import '../island/island_controller.dart';
import '../island/island_host.dart';
import '../widgets/playlist_art.dart';
import '../ytm/ytm_nav.dart';
import '../ytm/ytm_result_tiles.dart';
import 'add_folder_flow.dart';
import 'import_dialog.dart';

/// Filter chips above the playlist list. Downloaded keeps the playlists
/// downloaded on this device.
enum _Filter {
  all('All', null),
  local('Local', 'local'),
  youtube('YouTube', 'yt'),
  artists('Artists', null),
  downloaded('Downloaded', null);

  const _Filter(this.label, this.source);

  final String label;

  /// The playlist source the chip keeps; null keeps everything.
  final String? source;
}

/// The user's playlists, plus the entry points for creating one and for adding
/// a music folder.
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  _Filter _filter = _Filter.all;

  Future<void> _newPlaylist() async {
    final name = await showPlaylistNameDialog(
      context,
      title: 'New playlist',
      confirmLabel: 'Save',
    );
    if (name == null) return;
    final result = await ref
        .read(libraryRepositoryProvider)
        .createPlaylist(name);
    if (result is Err<String> && mounted) {
      Islands.of(context)
          .show("Couldn't create playlist", kind: IslandKind.failure);
    }
  }

  Future<void> _addFolder() => addMusicFolder(context, ref);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final playlists = ref.watch(playlistsProvider);
    final downloaded = _filter == _Filter.downloaded
        ? ref.watch(downloadEnabledPlaylistsProvider).value ?? const <String>{}
        : null;
    final artists = ref.watch(savedArtistsProvider).value ?? const [];
    final cards = ref.watch(libraryCardsProvider).value ?? false;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final motion = Motion.of(context);
    final chipMotion = AnimationStyle(
      duration: motion.standard,
      reverseDuration: motion.standard,
      curve: Motion.standardCurve,
      reverseCurve: Motion.standardCurve,
    );

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Your Library',
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('library.view'),
                  tooltip: cards ? 'Show as list' : 'Show as cards',
                  icon: Icon(
                    cards ? Icons.view_list_rounded : Icons.grid_view_rounded,
                  ),
                  onPressed: () => ref
                      .read(settingsRepositoryProvider)
                      .setBool(kLibraryCards, !cards),
                ),
                MenuButton(
                  tooltip: 'Add',
                  icon: const Icon(Icons.add),
                  panel: (_) => MenuPanel(
                    title: 'Add to your library',
                    rows: [
                      MenuEntry(
                        icon: Icons.playlist_add_rounded,
                        label: 'New playlist',
                        detail: 'Start with an empty playlist',
                        onChosen: _newPlaylist,
                      ),
                      MenuEntry(
                        icon: Icons.create_new_folder_outlined,
                        label: 'Add music folder',
                        detail: 'Songs from a folder on this device',
                        onChosen: _addFolder,
                      ),
                      MenuEntry(
                        icon: Icons.link_rounded,
                        label: 'Import from YouTube',
                        detail: 'Paste a YouTube Music playlist link',
                        onChosen: () => showImportDialog(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Wrap(
              spacing: 8,
              children: [
                for (final f in _Filter.values)
                  ChoiceChip(
                    label: Text(f.label),
                    chipAnimationStyle: ChipAnimationStyle(
                      selectAnimation: chipMotion,
                      avatarDrawerAnimation: chipMotion,
                    ),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
              ],
            ),
          ),
          Expanded(
            child: playlists.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) =>
                  const Center(child: Text("Couldn't load your playlists")),
              data: (all) {
                if (all.isEmpty && artists.isEmpty) {
                  return _EmptyLibrary(onAdd: _addFolder);
                }
                final source = _filter.source;
                final artistsOnly = _filter == _Filter.artists;
                final shown = [
                  if (!artistsOnly)
                    for (final pl in all)
                      if ((source == null || pl.source == source) &&
                          (downloaded == null || downloaded.contains(pl.id)))
                        pl,
                ];
                final shownArtists = [
                  if (_filter == _Filter.all || artistsOnly) ...artists,
                ];
                final count = shown.length + shownArtists.length;
                // Changing the filter or the view cross-fades to the new one.
                return AnimatedSwitcher(
                  duration: motion.standard,
                  switchInCurve: Motion.standardCurve,
                  switchOutCurve: Motion.standardCurve,
                  child: cards
                      ? _CardGrid(
                          key: ValueKey(('cards', _filter)),
                          count: count,
                          bottom: bottom,
                          itemBuilder: (i) => i < shown.length
                              ? _PlaylistCard(playlist: shown[i])
                              : _ArtistCard(
                                  artist: shownArtists[i - shown.length],
                                ),
                        )
                      : ListView.builder(
                          key: ValueKey(('list', _filter)),
                          padding: EdgeInsets.only(bottom: bottom + 16),
                          itemCount: count,
                          itemBuilder: (context, i) => i < shown.length
                              ? _PlaylistTile(playlist: shown[i])
                              : _ArtistTile(
                                  artist: shownArtists[i - shown.length],
                                ),
                        ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaylistTile extends StatelessWidget {
  const _PlaylistTile({required this.playlist});

  final PlaylistSummary playlist;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return InkWell(
      key: Key('library.playlist.${playlist.id}'),
      onTap: () => context.push('/library/playlist/${playlist.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            PlaylistArt(
              playlistId: playlist.id,
              coverRef: playlist.coverRef,
              size: 56,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _playlistSubtitle(playlist),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.mutedText, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArtistTile extends StatelessWidget {
  const _ArtistTile({required this.artist});

  final SavedArtist artist;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return InkWell(
      key: Key('library.artist.${artist.browseId}'),
      onTap: () => context.goYtmArtist(artist.browseId),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            YtmArtwork(
              artist.thumbnailUrl,
              seed: artist.browseId,
              size: 56,
              circle: true,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    artist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Artist',
                    style: TextStyle(color: colors.mutedText, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The card view (key `library.cards`): two or more columns, each card at
/// most [_maxCardWidth] wide, its cover as wide as the card.
class _CardGrid extends StatelessWidget {
  const _CardGrid({
    required this.count,
    required this.bottom,
    required this.itemBuilder,
    super.key,
  });

  final int count;
  final double bottom;
  final Widget Function(int index) itemBuilder;

  static const double _maxCardWidth = 190;
  static const double _padding = 8;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    // Room under the cover: the gap, a name line and a subtitle line.
    final textHeight =
        _CardText.gap + scaler.scale(14) * 1.35 + 2 + scaler.scale(12) * 1.35;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - 2 * _padding;
        final columns = (width / _maxCardWidth).ceil().clamp(2, 12);
        final cell = width / columns;
        return GridView.builder(
          key: const Key('library.cards'),
          padding: EdgeInsets.fromLTRB(_padding, 0, _padding, bottom + 16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            // The card's padding on both sides of the cover, then the text.
            mainAxisExtent: cell + textHeight + _CardTap.padding,
          ),
          itemCount: count,
          itemBuilder: (context, i) => itemBuilder(i),
        );
      },
    );
  }
}

/// A card's tap area: rounded ink around the cover and its text.
class _CardTap extends StatelessWidget {
  const _CardTap({required this.onTap, required this.child, super.key});

  final VoidCallback onTap;
  final Widget child;

  static const double padding = 8;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(colors.radius + 4),
      child: Padding(padding: const EdgeInsets.all(padding / 2), child: child),
    );
  }
}

/// The name and subtitle under a card's cover.
class _CardText extends StatelessWidget {
  const _CardText({
    required this.title,
    required this.subtitle,
    this.center = false,
  });

  final String title;
  final String subtitle;
  final bool center;

  static const double gap = 8;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final align = center ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment: center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        const SizedBox(height: gap),
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: TextStyle(
            color: colors.text,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: TextStyle(color: colors.mutedText, fontSize: 12, height: 1.35),
        ),
      ],
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({required this.playlist});

  final PlaylistSummary playlist;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return _CardTap(
      key: Key('library.playlist.${playlist.id}'),
      onTap: () => context.push('/library/playlist/${playlist.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) => PlaylistArt(
              playlistId: playlist.id,
              coverRef: playlist.coverRef,
              size: box.maxWidth,
              radius: colors.radius + 2,
            ),
          ),
          _CardText(
            title: playlist.name,
            subtitle: _playlistSubtitle(playlist),
          ),
        ],
      ),
    );
  }
}

class _ArtistCard extends StatelessWidget {
  const _ArtistCard({required this.artist});

  final SavedArtist artist;

  @override
  Widget build(BuildContext context) => _CardTap(
    key: Key('library.artist.${artist.browseId}'),
    onTap: () => context.goYtmArtist(artist.browseId),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) => YtmArtwork(
            artist.thumbnailUrl,
            seed: artist.browseId,
            size: box.maxWidth,
            circle: true,
          ),
        ),
        _CardText(title: artist.name, subtitle: 'Artist', center: true),
      ],
    ),
  );
}

/// "Local · 3 songs": where a playlist comes from and its size.
String _playlistSubtitle(PlaylistSummary playlist) {
  final source = playlist.source == 'yt' ? 'YouTube' : 'Local';
  final songs = playlist.trackCount == 1
      ? '1 song'
      : '${playlist.trackCount} songs';
  return '$source · $songs';
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.library_music_outlined,
              size: 48,
              color: colors.mutedText,
            ),
            const SizedBox(height: 16),
            Text(
              'No playlists yet',
              style: TextStyle(
                color: colors.text,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Add a folder with MP3 files to build your first playlist.',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.mutedText),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onAdd,
              child: const Text('Add a music folder'),
            ),
          ],
        ),
      ),
    );
  }
}
