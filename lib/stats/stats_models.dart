/// A stats period: the last [days] calendar days including today, in local
/// time.
enum StatsPeriod {
  week(7, '7 days'),
  month(30, '1 month'),
  halfYear(182, '6 months'),
  year(365, '12 months');

  const StatsPeriod(this.days, this.label);

  final int days;
  final String label;
}

/// Minutes heard in one bar of the chart: local [start] to [end] (exclusive).
class StatsBucket {
  const StatsBucket({
    required this.start,
    required this.end,
    required this.heard,
  });

  final DateTime start;
  final DateTime end;
  final Duration heard;
}

class ArtistStat {
  const ArtistStat({
    required this.name,
    required this.plays,
    required this.heard,
    this.artworkRef,
    this.sampleTrackId,
    this.photoUrl,
    this.browseId,
  });

  /// The most recently recorded spelling.
  final String name;
  final int plays;
  final Duration heard;

  /// Cover of the artist's most-played song in the period.
  final String? artworkRef;

  /// Id of that most-played song.
  final String? sampleTrackId;

  /// The artist's own photo; null when unknown.
  final String? photoUrl;

  /// The artist's YouTube Music channel; null when unknown.
  final String? browseId;

  ArtistStat copyWith({String? photoUrl, String? browseId}) => ArtistStat(
    name: name,
    plays: plays,
    heard: heard,
    artworkRef: artworkRef,
    sampleTrackId: sampleTrackId,
    photoUrl: photoUrl ?? this.photoUrl,
    browseId: browseId ?? this.browseId,
  );
}

class SongStat {
  const SongStat({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.mainArtist,
    required this.plays,
    required this.heard,
    this.artworkRef,
    this.videoId,
  });

  final String trackId;

  /// Title, artist line and cover from the latest listen's snapshots.
  final String title;
  final String artist;
  final String? artworkRef;

  /// The latest listen's main artist; empty when unknown.
  final String mainArtist;

  final int plays;
  final Duration heard;

  /// The YouTube video, for a YouTube song; null for any other.
  final String? videoId;

  /// The cover from [videoId]; null without one.
  String? get coverUrl =>
      videoId == null ? null : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

  /// The artist to show: the main artist, else the artist line.
  String get displayArtist => mainArtist.isEmpty ? artist : mainArtist;

  SongStat copyWith({String? videoId}) => SongStat(
    trackId: trackId,
    title: title,
    artist: artist,
    mainArtist: mainArtist,
    plays: plays,
    heard: heard,
    artworkRef: artworkRef,
    videoId: videoId ?? this.videoId,
  );
}

class PeriodStats {
  const PeriodStats({
    required this.period,
    required this.total,
    required this.previousTotal,
    required this.buckets,
    required this.topArtists,
    required this.topSongs,
  });

  final StatsPeriod period;
  final Duration total;

  /// Minutes in the same-length period just before; null when it has none.
  final Duration? previousTotal;
  final List<StatsBucket> buckets;

  /// At most 10 each, best first.
  final List<ArtistStat> topArtists;
  final List<SongStat> topSongs;

  /// No listens in the period (listens always have heard time).
  bool get isEmpty => total == Duration.zero;
}

/// The month or day of a year with the most listening.
class BusyTime {
  const BusyTime({
    required this.start,
    required this.isDay,
    required this.heard,
    required this.topSong,
  });

  /// Local midnight of the day, or of the month's first day.
  final DateTime start;

  /// A day rather than a month.
  final bool isDay;
  final Duration heard;

  /// The most-played song of that time; null when none reached a play.
  final SongStat? topSong;
}

/// A calendar year's listening, for the recap (SON-68).
class YearStats {
  const YearStats({
    required this.year,
    required this.total,
    required this.songCount,
    required this.artistCount,
    required this.firstListen,
    required this.months,
    required this.busiest,
    required this.topSongs,
    required this.topArtists,
  });

  final int year;
  final Duration total;

  /// Different songs and artists played at least once.
  final int songCount;
  final int artistCount;

  /// The local time of the year's first listen; null without any.
  final DateTime? firstListen;

  /// January up to now, or to December for a past year.
  final List<StatsBucket> months;

  /// The busiest month, or day while there are under three months of
  /// listening; null without any.
  final BusyTime? busiest;

  /// At most 10 each, best first, all played at least once.
  final List<SongStat> topSongs;
  final List<ArtistStat> topArtists;
}
