import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../account/account_service.dart';
import '../../library/library_repository.dart';
import '../../providers.dart';
import '../../theme/app_theme.dart';
import '../../theme/contrast.dart';
import '../account/auth_screens.dart';
import '../account/avatar.dart';
import '../downloads/download_ring.dart';
import '../downloads/downloads_sheet.dart';
import '../friends/friend_dot.dart';
import '../library/new_playlist.dart';
import '../motion/equalizer_bars.dart';
import '../motion/motion.dart';
import '../playlist/playlist_view.dart' show playlistCountText;
import '../widgets/playlist_art.dart';
import 'go_tab.dart';

/// The desktop sidebar, one panel: Home and the search field, the library's
/// playlists, then your profile and Settings. 300 px wide, or a 72 px icon
/// rail when [collapsed]. Rows highlight on hover; the open page's row is
/// filled.
class Sidebar extends ConsumerWidget {
  const Sidebar({
    required this.shell,
    required this.collapsed,
    required this.searchField,
    required this.onSearch,
    required this.onToggle,
    super.key,
  });

  static const double expandedWidth = 300;
  static const double collapsedWidth = 72;

  /// Shorter than this (a landscape phone with its keyboard up), the whole
  /// panel scrolls.
  static const double _minHeight = 320;

  final StatefulNavigationShell shell;
  final bool collapsed;

  /// Shown under Home; the rail has a search button instead.
  final Widget searchField;

  /// The rail's search button.
  final VoidCallback onSearch;

  /// Flips the user's collapse preference; null disables the button (the
  /// shell holds the sidebar collapsed to make room for the right pane).
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final path = GoRouterState.of(context).uri.path;
    final playlists = ref.watch(playlistsProvider).value ?? const [];
    final current = shell.currentIndex;
    // Settings and your profile share Home's branch but are not Home.
    final onSettings = path == '/settings' || path.startsWith('/settings/');
    final onProfile = path == '/profile';
    final playlistSelected = playlists.indexWhere(
      (p) => path.endsWith('/playlist/${p.id}'),
    );
    // On a playlist page only the playlist's row is marked.
    final onListedPlaylist = playlistSelected >= 0;
    final homeSelected =
        current == 0 && !onSettings && !onProfile && !onListedPlaylist;
    final panelColor = Color.alphaBlend(
      Colors.white.withAlpha(10),
      Color.alphaBlend(Colors.black.withAlpha(90), colors.background),
    );
    final playingColor = ensureAccentContrast(colors.accent, panelColor);
    final line = colors.text.withAlpha(20);

    final top = Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          ExcludeFocus(
            child: _NavItem(
              key: const Key('sidebar.home'),
              label: 'Home',
              collapsed: collapsed,
              selected: homeSelected,
              icon: _svg(
                homeSelected
                    ? 'assets/icons/home_filled.svg'
                    : 'assets/icons/home_outline.svg',
                colors,
              ),
              onTap: () => goTab(shell, 0),
            ),
          ),
          const SizedBox(height: 4),
          if (collapsed)
            ExcludeFocus(
              child: _NavItem(
                key: const Key('sidebar.search'),
                label: 'Search',
                collapsed: true,
                selected: current == 1 && !onListedPlaylist,
                icon: _svg(
                  current == 1
                      ? 'assets/icons/search_bold.svg'
                      : 'assets/icons/search.svg',
                  colors,
                ),
                onTap: onSearch,
              ),
            )
          else
            // The one thing in the sidebar that takes focus.
            searchField,
        ],
      ),
    );

    final toggle = IconButton(
      key: const Key('sidebar.toggle'),
      tooltip: collapsed ? 'Expand sidebar' : 'Collapse sidebar',
      iconSize: 20,
      color: colors.mutedText,
      icon: Icon(collapsed ? Icons.chevron_right : Icons.chevron_left),
      onPressed: onToggle,
    );
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: collapsed
          ? Center(child: toggle)
          : Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _LibraryHeading(
                      selected: current == 2 && !onListedPlaylist,
                      onTap: () => goTab(shell, 2),
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('sidebar.newPlaylist'),
                  tooltip: 'New playlist',
                  iconSize: 20,
                  color: colors.mutedText,
                  icon: const Icon(Icons.add),
                  onPressed: () => createNewPlaylist(context, ref),
                ),
                toggle,
              ],
            ),
    );

    final account = ref.watch(accountStateProvider).value;
    final accountItem = _NavItem(
      key: const Key('shell.account'),
      label: account is SignedIn ? 'Profile' : 'Log in',
      tooltip: accountTooltip(
        account,
        requestsWaiting: ref.watch(friendRequestsWaitingProvider),
      ),
      collapsed: collapsed,
      selected: onProfile,
      height: 48,
      icon: const AccountAvatarWithDot(size: 32),
      onTap: () => account is SignedIn
          ? context.go('/profile')
          : showAuthScreen(context, AuthStart.logIn),
    );
    final settingsItem = _NavItem(
      key: const Key('sidebar.settings'),
      label: 'Settings',
      collapsed: true,
      selected: onSettings,
      icon: Icon(
        onSettings ? Icons.settings : Icons.settings_outlined,
        size: 20,
        color: onSettings ? colors.text : colors.mutedText,
      ),
      onTap: () => context.go('/settings'),
    );
    final bottom = Padding(
      padding: const EdgeInsets.all(8),
      child: collapsed
          ? Column(children: [accountItem, settingsItem])
          : Row(
              children: [
                Expanded(child: accountItem),
                const SizedBox(width: 4),
                SizedBox(width: 40, child: settingsItem),
              ],
            ),
    );

    final panel = Column(
      children: [
        top,
        Divider(height: 1, indent: 8, endIndent: 8, color: line),
        // Buttons in the chrome must not take focus, or Space would re-press
        // the last one clicked.
        Expanded(
          child: ExcludeFocus(
            child: Column(
              children: [
                header,
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: DownloadsIndicator(compact: collapsed),
                ),
                Expanded(
                  child: ListView.builder(
                    // The rail leaves the covers less room at the sides.
                    padding: EdgeInsets.fromLTRB(
                      collapsed ? 4 : 8,
                      0,
                      collapsed ? 4 : 8,
                      8,
                    ),
                    itemCount: playlists.length,
                    itemBuilder: (context, i) => _PlaylistRow(
                      playlist: playlists[i],
                      collapsed: collapsed,
                      selected: i == playlistSelected,
                      colors: colors,
                      playingColor: playingColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: line),
        ExcludeFocus(child: bottom),
      ],
    );

    return SizedBox(
      key: const Key('sidebar'),
      width: collapsed ? collapsedWidth : expandedWidth,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        // A Material (not a plain coloured box) so ink effects show above the
        // fill.
        child: Material(
          color: panelColor,
          borderRadius: BorderRadius.circular(colors.radius + 4),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              primary: false,
              child: SizedBox(
                height: math.max(constraints.maxHeight, _minHeight),
                child: panel,
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _svg(String asset, SongiesColors colors) => SvgPicture.asset(
    asset,
    width: 22,
    height: 22,
    colorFilter: ColorFilter.mode(colors.text, BlendMode.srcIn),
  );
}

/// The small "LIBRARY" heading above the playlists; opens the Library page.
class _LibraryHeading extends StatelessWidget {
  const _LibraryHeading({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Library',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: const Key('sidebar.library'),
        borderRadius: BorderRadius.circular(colors.radius),
        hoverColor: Colors.transparent,
        onTap: onTap,
        child: _HoverHighlight(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Text(
              'LIBRARY',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? colors.text : colors.mutedText,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One icon + label row, filled when [selected]; icon only when [collapsed].
/// The tooltip is [tooltip], else the label of a collapsed row.
class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.label,
    required this.icon,
    required this.collapsed,
    required this.selected,
    required this.onTap,
    this.tooltip,
    this.height = 40,
    super.key,
  });

  final String label;
  final String? tooltip;
  final Widget icon;
  final bool collapsed;
  final bool selected;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final radius = BorderRadius.circular(colors.radius);
    final message = tooltip ?? (collapsed ? label : null);
    return Semantics(
      button: true,
      selected: selected,
      label: tooltip == null || tooltip == label ? label : '$label, $tooltip',
      excludeSemantics: true,
      // Excluding the child's semantics drops its tap too.
      onTap: onTap,
      child: Tooltip(
        message: message ?? '',
        triggerMode: message == null ? TooltipTriggerMode.manual : null,
        child: InkWell(
          borderRadius: radius,
          hoverColor: Colors.transparent,
          onTap: onTap,
          child: _HoverHighlight(
            child: Container(
              height: height,
              decoration: BoxDecoration(
                color: selected ? colors.text.withAlpha(20) : null,
                borderRadius: radius,
              ),
              child: Row(
                mainAxisAlignment: collapsed
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (!collapsed) const SizedBox(width: 8),
                  icon,
                  if (!collapsed) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaylistRow extends ConsumerWidget {
  const _PlaylistRow({
    required this.playlist,
    required this.collapsed,
    required this.selected,
    required this.colors,
    required this.playingColor,
  });

  static const double height = 60;

  final PlaylistSummary playlist;
  final bool collapsed;
  final bool selected;
  final SongiesColors colors;

  /// The name's colour while the player plays from this playlist.
  final Color playingColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSource = ref.watch(
      playerStateProvider.select(
        (s) =>
            s.value?.current != null &&
            s.value?.sourcePlaylistId == playlist.id,
      ),
    );
    final playing =
        isSource &&
        ref.watch(playerStateProvider.select((s) => s.value?.playing ?? false));
    Widget art = PlaylistArt(
      playlistId: playlist.id,
      coverRef: playlist.coverRef,
      size: 44,
    );
    if (isSource && collapsed) {
      art = Stack(
        children: [
          art,
          Positioned(
            right: 2,
            bottom: 2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withAlpha(150),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: EqualizerBars(playing: playing, size: 12),
              ),
            ),
          ),
        ],
      );
    }
    return Tooltip(
      message: collapsed ? playlist.name : '',
      triggerMode: collapsed ? null : TooltipTriggerMode.manual,
      child: InkWell(
        key: Key('sidebar.playlist.${playlist.id}'),
        borderRadius: BorderRadius.circular(colors.radius),
        hoverColor: Colors.transparent,
        onTap: () => context.go('/library/playlist/${playlist.id}'),
        child: _HoverHighlight(
          highlightKey: Key('sidebar.hover.playlist.${playlist.id}'),
          child: Container(
            key: Key('sidebar.fill.playlist.${playlist.id}'),
            height: height,
            decoration: BoxDecoration(
              color: selected ? colors.text.withAlpha(20) : null,
              borderRadius: BorderRadius.circular(colors.radius),
            ),
            padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 8),
            child: Row(
              mainAxisAlignment: collapsed
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                art,
                if (!collapsed) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          playlist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isSource ? playingColor : colors.text,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                playlistCountText(playlist.trackCount),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.mutedText,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            DownloadRing(playlistId: playlist.id),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (isSource) ...[
                    const SizedBox(width: 8),
                    EqualizerBars(playing: playing),
                    const SizedBox(width: 4),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A soft fill behind [child] while the mouse is over it, fading in and out
/// over [Motion.quick].
class _HoverHighlight extends StatefulWidget {
  const _HoverHighlight({required this.child, this.highlightKey});

  final Widget child;

  /// The key of the fill (an [AnimatedContainer]).
  final Key? highlightKey;

  @override
  State<_HoverHighlight> createState() => _HoverHighlightState();
}

class _HoverHighlightState extends State<_HoverHighlight> {
  bool _hovered = false;

  void _setHovered(bool hovered) {
    if (hovered != _hovered) setState(() => _hovered = hovered);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<SongiesColors>()!;
    return MouseRegion(
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: AnimatedContainer(
        key: widget.highlightKey,
        duration: Motion.of(context).quick,
        decoration: BoxDecoration(
          color: colors.text.withAlpha(_hovered ? 13 : 0),
          borderRadius: BorderRadius.circular(colors.radius),
        ),
        child: widget.child,
      ),
    );
  }
}
