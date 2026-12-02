import '../../core/text_normalize.dart';
import '../../library/library_repository.dart';

/// How a playlist page orders its songs (SON-7). Kept per playlist on this
/// device.
enum PlaylistSort {
  added('Default'),
  title('Title'),
  duration('Duration');

  const PlaylistSort(this.label);

  final String label;
}

/// A [PlaylistSort] and its direction (SON-48).
typedef PlaylistOrder = ({PlaylistSort sort, bool descending});

/// The order added, oldest first: the only one songs can be dragged in.
const PlaylistOrder defaultPlaylistOrder = (
  sort: PlaylistSort.added,
  descending: false,
);

const String _descendingSuffix = ':desc';

/// How [order] is stored: "title", "title:desc"; null for the default.
String? storedPlaylistOrder(PlaylistOrder order) =>
    order == defaultPlaylistOrder
    ? null
    : '${order.sort.name}${order.descending ? _descendingSuffix : ''}';

/// The order stored as [value], or the default for none or an unknown one.
PlaylistOrder playlistOrderFrom(String? value) {
  if (value == null) return defaultPlaylistOrder;
  final descending = value.endsWith(_descendingSuffix);
  final name = descending
      ? value.substring(0, value.length - _descendingSuffix.length)
      : value;
  final sort = PlaylistSort.values.where((s) => s.name == name).firstOrNull;
  return sort == null
      ? defaultPlaylistOrder
      : (sort: sort, descending: descending);
}

/// The rows a playlist page shows: those matching [query] (title, artist or
/// album, ignoring case and accents), in [sort] order, turned around when
/// [descending]. Ties keep the order added.
List<PlaylistTrack> playlistView(
  List<PlaylistTrack> rows,
  PlaylistSort sort,
  String query, {
  bool descending = false,
}) {
  final q = normalizeForSearch(query);
  final shown = q.isEmpty
      ? [...rows]
      : [
          for (final r in rows)
            if (normalizeForSearch(
              '${r.track.title} ${r.track.artist} ${r.track.album ?? ''}',
            ).contains(q))
              r,
        ];
  final sign = descending ? -1 : 1;
  switch (sort) {
    case PlaylistSort.added:
      return descending ? shown.reversed.toList() : shown;
    case PlaylistSort.title:
      final keys = {
        for (final r in shown) r: normalizeForSearch(r.track.title),
      };
      return _stableSort(shown, (a, b) => sign * keys[a]!.compareTo(keys[b]!));
    case PlaylistSort.duration:
      return _stableSort(
        shown,
        (a, b) => sign * a.track.durationMs.compareTo(b.track.durationMs),
      );
  }
}

List<T> _stableSort<T>(List<T> list, int Function(T, T) compare) {
  final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
  indexed.sort((a, b) {
    final c = compare(a.$2, b.$2);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// "1 song", "12 songs".
String playlistCountText(int count) => count == 1 ? '1 song' : '$count songs';

/// A playlist's total length: "45 sec" under a minute, "10 min" under an
/// hour, else "1 h 6 min"; "0 min" when empty.
String playlistLengthText(int durationMs) {
  if (durationMs <= 0) return '0 min';
  final seconds = durationMs ~/ Duration.millisecondsPerSecond;
  if (seconds < 60) return '$seconds sec';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${minutes % 60} min';
}
