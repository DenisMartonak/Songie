import 'dart:async';

import 'package:drift/drift.dart';

import '../data/database.dart';
import 'stats_models.dart';

/// Listening statistics computed from the `listens` table.
///
/// Days are local calendar days. Internally every local time is kept as a
/// "wall clock" value: its local fields stored in a UTC [DateTime], so day
/// arithmetic never crosses a DST jump and an injected `toLocal` (tests)
/// works the same way as the real time zone.
class StatsRepository {
  StatsRepository(
    this._db, {
    DateTime Function() now = DateTime.now,
    DateTime Function(DateTime utc)? toLocal,
    Duration throttle = const Duration(seconds: 5),
  }) : _now = now, // ignore: prefer_initializing_formals
       _toLocal = toLocal ?? ((u) => u.toLocal()),
       _throttle = throttle; // ignore: prefer_initializing_formals

  final AppDatabase _db;
  final DateTime Function() _now;
  final DateTime Function(DateTime utc) _toLocal;
  final Duration _throttle;

  static const _topCount = 10;

  /// Stats for [p], ending today.
  Future<PeriodStats> period(StatsPeriod p) async {
    final today = _day(_wall(_now().toUtc()));
    final end = _addDays(today, 1);
    final start = _addDays(today, -(p.days - 1));
    final prevStart = _addDays(start, -p.days);

    final t = _db.listens;

    // The previous period only needs its total: one indexed SUM. COUNT keeps
    // an empty previous period apart from a zero total.
    final prev = await _db
        .customSelect(
          'SELECT COUNT(*) AS n, COALESCE(SUM(heard_ms), 0) AS ms '
          'FROM listens '
          'WHERE started_at >= ? AND started_at < ? AND deleted = 0',
          variables: [
            Variable<DateTime>(_utcOf(prevStart)),
            Variable<DateTime>(_utcOf(start)),
          ],
          readsFrom: {t},
        )
        .getSingle();

    // The bound is a day early so it is safe for any UTC offset; rows are
    // then placed exactly by their local time below.
    final rows = await _rows(start.subtract(const Duration(days: 1)));

    final buckets = _bucketRanges(p, start, end);
    final bucketHeard = List<int>.filled(buckets.length, 0);
    final tally = _Tally();

    for (final r in rows) {
      final local = _wall(r.read<DateTime>('started_at').toUtc());
      if (local.isBefore(start) || !local.isBefore(end)) continue;
      bucketHeard[_bucketIndex(p, start, local)] += r.read<int>('heard_ms');
      tally.add(r);
    }

    return PeriodStats(
      period: p,
      total: Duration(milliseconds: tally.heardMs),
      previousTotal: prev.read<int>('n') > 0
          ? Duration(milliseconds: prev.read<int>('ms'))
          : null,
      buckets: [
        for (var i = 0; i < buckets.length; i++)
          StatsBucket(
            start: _localOf(buckets[i].$1),
            end: _localOf(buckets[i].$2),
            heard: Duration(milliseconds: bucketHeard[i]),
          ),
      ],
      topArtists: await _artistStats(tally.topArtists()),
      topSongs: await _songStats(tally.topSongs()),
    );
  }

  /// The calendar [year] in local time, up to now while it lasts. Counts and
  /// ranks as [period] does, but leaves out what never reached a play.
  Future<YearStats> year(int year) async {
    final now = _wall(_now().toUtc());
    final tomorrow = _addDays(_day(now), 1);
    final start = DateTime.utc(year);
    final yearEnd = DateTime.utc(year + 1);
    final end = tomorrow.isBefore(yearEnd) ? tomorrow : yearEnd;

    final rows = await _rows(_utcOf(start), to: _utcOf(end));
    final tally = _Tally();
    final months = List<int>.filled(12, 0);
    // By day, in order. Only midnights are turned into UTC, not every row's
    // time into local: that took longer than the query.
    final days = <(DateTime, List<QueryRow>, int)>[];
    var at = 0;
    for (var day = start; at < rows.length; day = _addDays(day, 1)) {
      final midnight = _seconds(_utcOf(_addDays(day, 1)));
      final from = at;
      var ms = 0;
      while (at < rows.length && rows[at].read<int>('started_at') < midnight) {
        tally.add(rows[at]);
        ms += rows[at].read<int>('heard_ms');
        at++;
      }
      if (at == from) continue;
      months[day.month - 1] += ms;
      days.add((day, rows.sublist(from, at), ms));
    }

    BusyTime? busiest;
    if (days.isNotEmpty) {
      final last = now.isBefore(yearEnd) ? now : yearEnd;
      final isDay = days.first.$1.isAfter(
        DateTime.utc(last.year, last.month - 3, last.day),
      );
      // The earliest of equals.
      final times = isDay
          ? {for (final (day, _, ms) in days) day: ms}
          : {
              for (var m = 0; m < 12; m++)
                if (months[m] > 0) DateTime.utc(year, m + 1): months[m],
            };
      final best = times.entries.reduce((a, b) => b.value > a.value ? b : a);
      final its = _Tally();
      for (final (day, listens, _) in days) {
        if (isDay ? day == best.key : day.month == best.key.month) {
          listens.forEach(its.add);
        }
      }
      final top = await _songStats(its.topSongs(count: 1, played: true));
      busiest = BusyTime(
        start: _localOf(best.key),
        isDay: isDay,
        heard: Duration(milliseconds: best.value),
        topSong: top.firstOrNull,
      );
    }

    final shownMonths = end == yearEnd ? 12 : _addDays(end, -1).month;
    return YearStats(
      year: year,
      total: Duration(milliseconds: tally.heardMs),
      songCount: tally.songs.values.where((s) => s.plays > 0).length,
      artistCount: tally.artists.values.where((a) => a.plays > 0).length,
      firstListen: days.isEmpty ? null : _localOf(days.first.$1),
      months: [
        for (var m = 1; m <= shownMonths; m++)
          StatsBucket(
            start: DateTime(year, m),
            end: DateTime(year, m + 1),
            heard: Duration(milliseconds: months[m - 1]),
          ),
      ],
      busiest: busiest,
      topSongs: await _songStats(tally.topSongs(played: true)),
      topArtists: await _artistStats(tally.topArtists(played: true)),
    );
  }

  /// [utc] as the database keeps times.
  static int _seconds(DateTime utc) => utc.millisecondsSinceEpoch ~/ 1000;

  /// How much was heard in the calendar [year]: one indexed SUM.
  Future<Duration> heardIn(int year) async {
    final r = await _db
        .customSelect(
          'SELECT COALESCE(SUM(heard_ms), 0) AS ms FROM listens '
          'WHERE started_at >= ? AND started_at < ? AND deleted = 0',
          variables: [
            Variable<DateTime>(_utcOf(DateTime.utc(year))),
            Variable<DateTime>(_utcOf(DateTime.utc(year + 1))),
          ],
          readsFrom: {_db.listens},
        )
        .getSingle();
    return Duration(milliseconds: r.read<int>('ms'));
  }

  /// The listens from [from] on (before [to]), oldest first: one indexed
  /// range query over the few columns needed (a narrow raw select: mapping
  /// whole rows dominated the cost). Ties on started_at are ordered by
  /// local_seq, then id, so "latest" is stable.
  Future<List<QueryRow>> _rows(DateTime from, {DateTime? to}) => _db
      .customSelect(
        'SELECT id, track_id, started_at, heard_ms, counted, main_artist, '
        'title_snapshot FROM listens '
        'WHERE started_at >= ? ${to == null ? '' : 'AND started_at < ? '}'
        'AND deleted = 0 '
        'ORDER BY started_at, local_seq, id',
        variables: [
          Variable<DateTime>(from),
          if (to != null) Variable<DateTime>(to),
        ],
        readsFrom: {_db.listens},
      )
      .get();

  /// The latest listens of [songs], by id: their snapshots are shown.
  Future<Map<String, ListenRow>> _snapshots(Iterable<_SongAcc> songs) async {
    final ids = {for (final s in songs) s.latestId};
    return {
      for (final r in await (_db.select(
        _db.listens,
      )..where((l) => l.id.isIn(ids))).get())
        r.id: r,
    };
  }

  Future<List<ArtistStat>> _artistStats(List<_ArtistAcc> artists) async {
    final samples = {for (final a in artists) a: a.mostPlayed()};
    final snapshots = await _snapshots(samples.values);
    return [
      for (final a in artists)
        ArtistStat(
          name: a.name,
          plays: a.plays,
          heard: Duration(milliseconds: a.heardMs),
          artworkRef: snapshots[samples[a]!.latestId]?.artworkRef,
          sampleTrackId: samples[a]!.trackId,
        ),
    ];
  }

  Future<List<SongStat>> _songStats(List<_SongAcc> songs) async {
    if (songs.isEmpty) return const [];
    final snapshots = await _snapshots(songs);
    // YouTube video ids of the songs shown, from their tracks.
    final ids = [for (final s in songs) s.trackId];
    final videoIds = {
      for (final r
          in await _db
              .customSelect(
                'SELECT id, yt_video_id FROM tracks '
                "WHERE source = 'yt' AND yt_video_id IS NOT NULL "
                'AND id IN (${List.filled(ids.length, '?').join(',')})',
                variables: [for (final id in ids) Variable<String>(id)],
                readsFrom: {_db.tracks},
              )
              .get())
        r.read<String>('id'): r.read<String>('yt_video_id'),
    };
    return [
      for (final s in songs)
        SongStat(
          trackId: s.trackId,
          title: s.title,
          artist: snapshots[s.latestId]?.artistSnapshot ?? '',
          mainArtist: s.mainArtist,
          artworkRef: snapshots[s.latestId]?.artworkRef,
          plays: s.plays,
          heard: Duration(milliseconds: s.heardMs),
          videoId: videoIds[s.trackId],
        ),
    ];
  }

  /// [period] now and again whenever `listens` changes, at most once per
  /// throttle window (the last change in a burst is always emitted).
  Stream<PeriodStats> watch(StatsPeriod p) {
    late final StreamController<PeriodStats> out;
    StreamSubscription<void>? updates;
    Timer? cooldown;
    var pending = false;
    var chain = Future<void>.value();

    void emit() {
      chain = chain.then((_) async {
        try {
          final s = await period(p);
          if (!out.isClosed) out.add(s);
        } catch (e, st) {
          if (!out.isClosed) out.addError(e, st);
        }
      });
    }

    void fire() {
      emit();
      cooldown = Timer(_throttle, () {
        cooldown = null;
        if (pending) {
          pending = false;
          fire();
        }
      });
    }

    out = StreamController<PeriodStats>(
      onListen: () {
        emit();
        updates = _db
            .tableUpdates(TableUpdateQuery.onTable(_db.listens))
            .listen((_) => cooldown == null ? fire() : pending = true);
      },
      onCancel: () async {
        cooldown?.cancel();
        await updates?.cancel();
        await out.close();
      },
    );
    return out.stream;
  }

  /// The local wall-clock time of [utc], as a UTC-flagged value.
  DateTime _wall(DateTime utc) {
    final l = _toLocal(utc);
    return DateTime.utc(
      l.year,
      l.month,
      l.day,
      l.hour,
      l.minute,
      l.second,
      l.millisecond,
    );
  }

  /// The UTC instant of wall-clock time [wall] (exact outside a DST gap):
  /// subtract the offset, then re-check it at the guessed instant.
  DateTime _utcOf(DateTime wall) {
    final guess = wall.subtract(_wall(wall).difference(wall));
    return wall.subtract(_wall(guess).difference(guess));
  }

  static DateTime _day(DateTime w) => DateTime.utc(w.year, w.month, w.day);

  static DateTime _addDays(DateTime day, int n) =>
      DateTime.utc(day.year, day.month, day.day + n);

  /// Local midnight for a wall-clock day (DST-aware via [DateTime.new]).
  static DateTime _localOf(DateTime day) =>
      DateTime(day.year, day.month, day.day);

  static List<(DateTime, DateTime)> _bucketRanges(
    StatsPeriod p,
    DateTime start,
    DateTime end,
  ) {
    switch (p) {
      case StatsPeriod.week:
      case StatsPeriod.month:
        return [
          for (var i = 0; i < p.days; i++)
            (_addDays(start, i), _addDays(start, i + 1)),
        ];
      case StatsPeriod.halfYear:
        return [
          for (var i = 0; i < p.days ~/ 7; i++)
            (_addDays(start, i * 7), _addDays(start, i * 7 + 7)),
        ];
      case StatsPeriod.year:
        final out = <(DateTime, DateTime)>[];
        var from = start;
        while (from.isBefore(end)) {
          final next = DateTime.utc(from.year, from.month + 1);
          final to = next.isBefore(end) ? next : end;
          out.add((from, to));
          from = to;
        }
        return out;
    }
  }

  static int _bucketIndex(StatsPeriod p, DateTime start, DateTime local) {
    final day = _day(local).difference(start).inDays;
    return switch (p) {
      StatsPeriod.week || StatsPeriod.month => day,
      StatsPeriod.halfYear => day ~/ 7,
      StatsPeriod.year =>
        (local.year * 12 + local.month) - (start.year * 12 + start.month),
    };
  }
}

abstract class _Acc {
  int plays = 0;
  int heardMs = 0;

  void add(int ms, bool counted) {
    if (counted) plays++;
    heardMs += ms;
  }
}

class _SongAcc extends _Acc {
  _SongAcc(this.trackId);

  final String trackId;

  /// Id, title and main artist of the most recent listen.
  String latestId = '';
  String title = '';
  String mainArtist = '';
}

class _ArtistAcc extends _Acc {
  String name = '';

  /// This artist's songs in the period (each with its own totals).
  final songs = <String, _SongAcc>{};

  /// The most-played song, ties broken by minutes.
  _SongAcc mostPlayed() => songs.values.reduce(
    (best, s) =>
        s.plays > best.plays ||
            (s.plays == best.plays && s.heardMs > best.heardMs)
        ? s
        : best,
  );
}

/// Adds up listens by song and by artist.
class _Tally {
  int heardMs = 0;
  final songs = <String, _SongAcc>{};
  final artists = <String, _ArtistAcc>{};

  /// Adds a row of [StatsRepository._rows]. Rows come oldest first, so the
  /// last write wins as "latest".
  void add(QueryRow r) {
    final ms = r.read<int>('heard_ms');
    heardMs += ms;
    final counted = r.read<bool>('counted');
    final trackId = r.read<String>('track_id');
    final name = r.read<String>('main_artist').trim();
    final song = songs.putIfAbsent(trackId, () => _SongAcc(trackId))
      ..add(ms, counted)
      ..latestId = r.read<String>('id')
      ..title = r.read<String>('title_snapshot')
      ..mainArtist = name;

    if (name.isEmpty) return;
    final artist = artists.putIfAbsent(name.toLowerCase(), _ArtistAcc.new)
      ..add(ms, counted)
      ..name = name;
    artist.songs[trackId] = song;
  }

  /// The best [count] songs; only those with a play when [played].
  List<_SongAcc> topSongs({
    int count = StatsRepository._topCount,
    bool played = false,
  }) =>
      (songs.values.where((s) => !played || s.plays > 0).toList()
            ..sort((a, b) => _rank(a, b, a.title, b.title)))
          .take(count)
          .toList();

  List<_ArtistAcc> topArtists({bool played = false}) =>
      (artists.values.where((a) => !played || a.plays > 0).toList()
            ..sort((a, b) => _rank(a, b, a.name, b.name)))
          .take(StatsRepository._topCount)
          .toList();

  /// Plays, then minutes (both descending), then name.
  static int _rank(_Acc a, _Acc b, String an, String bn) {
    final byPlays = b.plays.compareTo(a.plays);
    if (byPlays != 0) return byPlays;
    final byHeard = b.heardMs.compareTo(a.heardMs);
    if (byHeard != 0) return byHeard;
    final byName = an.toLowerCase().compareTo(bn.toLowerCase());
    return byName != 0 ? byName : an.compareTo(bn);
  }
}
