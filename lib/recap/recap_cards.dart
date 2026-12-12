import '../stats/stats_models.dart';

/// The recap's cards, in order.
enum RecapCardKind {
  intro,
  minutes,
  variety,
  busiest,
  topArtists,
  topSong,
  topSongs,
  summary,
}

/// One card and the song it plays, whose cover gives it its colours.
class RecapCard {
  const RecapCard(this.kind, {this.trackId, this.artworkRef});

  final RecapCardKind kind;

  /// Null only in a year without a single play.
  final String? trackId;
  final String? artworkRef;
}

/// The cards of [year]. Different songs where the year has enough of them;
/// with fewer, they come round again, so every card has one. Cards about songs
/// or artists are left out of a year without any.
List<RecapCard> recapCards(YearStats year) {
  final songs = year.topSongs;
  RecapCard card(RecapCardKind kind, int rank) {
    if (songs.isEmpty) return RecapCard(kind);
    final s = songs[rank % songs.length];
    return RecapCard(kind, trackId: s.trackId, artworkRef: s.artworkRef);
  }

  final busy = year.busiest?.topSong;
  final artist = year.topArtists.firstOrNull;
  final cards = [
    card(RecapCardKind.intro, 1),
    card(RecapCardKind.minutes, 2),
    card(RecapCardKind.variety, 3),
    busy == null
        ? card(RecapCardKind.busiest, 0)
        : RecapCard(
            RecapCardKind.busiest,
            trackId: busy.trackId,
            artworkRef: busy.artworkRef,
          ),
    artist?.sampleTrackId == null
        ? card(RecapCardKind.topArtists, 0)
        : RecapCard(
            RecapCardKind.topArtists,
            trackId: artist!.sampleTrackId,
            artworkRef: artist.artworkRef,
          ),
    card(RecapCardKind.topSong, 0),
    card(RecapCardKind.topSongs, 4),
    card(RecapCardKind.summary, 0),
  ];
  return [
    for (final c in cards)
      if (switch (c.kind) {
        RecapCardKind.variety ||
        RecapCardKind.topSong ||
        RecapCardKind.topSongs => songs.isNotEmpty,
        RecapCardKind.topArtists => artist != null,
        RecapCardKind.busiest => year.busiest != null,
        _ => true,
      })
        c,
  ];
}
