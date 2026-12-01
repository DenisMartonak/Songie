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

  /// The sort stored as [name], or [added] for none or an unknown one.
  static PlaylistSort fromStored(String? name) =>
      values.where((s) => s.name == name).firstOrNull ?? added;
}

/// The rows a playlist page shows: those matching [query] (title, artist or
/// album, ignoring case and accents), in [sort] order. Ties keep the order
/// added.
List<PlaylistTrack> playlistView(
  List<PlaylistTrack> rows,
  PlaylistSort sort,
  String query,
) {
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
  switch (sort) {
    case PlaylistSort.added:
      return shown;
    case PlaylistSort.title:
      final keys = {
        for (final r in shown) r: normalizeForSearch(r.track.title),
      };
      return _stableSort(shown, (a, b) => keys[a]!.compareTo(keys[b]!));
    case PlaylistSort.duration:
      return _stableSort(
        shown,
        (a, b) => a.track.durationMs.compareTo(b.track.durationMs),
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
