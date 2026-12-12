import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../recap/recap_cards.dart';
import '../../stats/stats_models.dart';
import '../../theme/app_theme.dart';
import '../motion/motion.dart';
import '../widgets/profile_art.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// "November 2".
String _dayText(DateTime d) => '${_months[d.month - 1]} ${d.day}';

/// 4210 as "4,210".
String recapNumber(int n) {
  final digits = '$n';
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return '$out';
}

String _count(int n, String one, String many) =>
    '${recapNumber(n)} ${n == 1 ? one : many}';

/// What [heard] comes to; null when the minutes say enough.
String? recapInOtherWords(Duration heard) {
  final hours = (heard.inMinutes / 60).round();
  if (heard.inMinutes < 120) return null;
  if (hours < 48) return "That's about $hours hours.";
  return "That's about ${(heard.inMinutes / (24 * 60)).round()} full days.";
}

/// What card [kind] says about [year].
class RecapCardView extends StatelessWidget {
  const RecapCardView({required this.kind, required this.year, super.key});

  final RecapCardKind kind;
  final YearStats year;

  static const double _maxWidth = 560;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      // Shrinks rather than overflows: small windows, large text.
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: math.min(constraints.maxWidth - 48, _maxWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: switch (kind) {
                RecapCardKind.intro => _intro(),
                RecapCardKind.minutes => _minutes(),
                RecapCardKind.variety => _variety(),
                RecapCardKind.busiest => _busiest(),
                RecapCardKind.topArtists => _topArtists(),
                RecapCardKind.topSong => _topSong(),
                RecapCardKind.topSongs => _topSongs(),
                RecapCardKind.summary => _summary(),
              },
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _intro() {
    final first = year.firstListen;
    return [
      _Enter(0, child: _Text('Your ${year.year}', size: 64, weight: 800)),
      const _Enter(1, child: _Text('in music', size: 40, weight: 700)),
      if (first != null && first.month > 1)
        _Enter(
          4,
          child: Padding(
            padding: const EdgeInsets.only(top: 24),
            child: _Text('Since ${_dayText(first)}', size: 18),
          ),
        ),
    ];
  }

  List<Widget> _minutes() {
    final words = recapInOtherWords(year.total);
    return [
      const _Enter(0, child: _Text('You listened for', size: 24)),
      _Enter(1, child: _Number(year.total.inMinutes, size: 96)),
      _Enter(
        1,
        child: _Text(
          year.total.inMinutes == 1 ? 'minute' : 'minutes',
          size: 32,
          weight: 700,
        ),
      ),
      if (words != null)
        _Enter(
          8,
          child: Padding(
            padding: const EdgeInsets.only(top: 24),
            child: _Text(words, size: 20),
          ),
        ),
    ];
  }

  List<Widget> _variety() => [
    const _Enter(0, child: _Text('You played', size: 24)),
    _Enter(1, child: _Number(year.songCount, size: 88)),
    _Enter(
      1,
      child: _Text(
        year.songCount == 1 ? 'song' : 'different songs',
        size: 28,
        weight: 700,
      ),
    ),
    if (year.artistCount > 0) ...[
      const SizedBox(height: 28),
      const _Enter(6, child: _Text('by', size: 20)),
      _Enter(7, child: _Number(year.artistCount, size: 64)),
      _Enter(
        7,
        child: _Text(
          year.artistCount == 1 ? 'artist' : 'artists',
          size: 28,
          weight: 700,
        ),
      ),
    ],
  ];

  List<Widget> _busiest() {
    final busy = year.busiest;
    if (busy == null) return const [];
    return [
      _Enter(
        0,
        child: _Text(
          'Your biggest ${busy.isDay ? 'day' : 'month'} was',
          size: 24,
        ),
      ),
      _Enter(
        2,
        child: _Text(
          busy.isDay ? _dayText(busy.start) : _months[busy.start.month - 1],
          size: 56,
          weight: 800,
        ),
      ),
      _Enter(
        4,
        child: _Text(
          _count(busy.heard.inMinutes, 'minute', 'minutes'),
          size: 22,
        ),
      ),
      if (!busy.isDay)
        _Enter(
          5,
          child: Padding(
            padding: const EdgeInsets.only(top: 32),
            child: _MonthBars(months: year.months, busiest: busy.start.month),
          ),
        ),
    ];
  }

  List<Widget> _topArtists() => [
    const _Enter(0, child: _Text('Your top artists', size: 32, weight: 800)),
    const SizedBox(height: 24),
    for (final (i, a) in year.topArtists.take(5).indexed)
      _Enter(
        2 + i * 2,
        child: _Row(
          rank: i + 1,
          art: _ArtistArt(a, size: 56),
          title: a.name,
          detail: _count(a.heard.inMinutes, 'minute', 'minutes'),
        ),
      ),
  ];

  List<Widget> _topSong() {
    final s = year.topSongs.firstOrNull;
    if (s == null) return const [];
    return [
      const _Enter(0, child: _Text('Your number one song', size: 24)),
      const SizedBox(height: 24),
      _Enter(2, child: _SongArt(s, size: 260)),
      const SizedBox(height: 24),
      _Enter(5, child: _Text(s.title, size: 32, weight: 800, lines: 2)),
      _Enter(6, child: _Text(s.displayArtist, size: 20)),
      const SizedBox(height: 12),
      _Enter(
        8,
        child: _Text('Played ${_count(s.plays, 'time', 'times')}', size: 18),
      ),
    ];
  }

  List<Widget> _topSongs() => [
    const _Enter(0, child: _Text('Your top songs', size: 32, weight: 800)),
    const SizedBox(height: 24),
    for (final (i, s) in year.topSongs.take(5).indexed)
      _Enter(
        2 + i * 2,
        child: _Row(
          rank: i + 1,
          art: _SongArt(s, size: 56),
          title: s.title,
          detail: s.displayArtist,
        ),
      ),
  ];

  List<Widget> _summary() {
    final busy = year.busiest;
    return [
      _Enter(0, child: _Text('Your ${year.year}', size: 40, weight: 800)),
      const SizedBox(height: 20),
      _Enter(
        1,
        child: Row(
          children: [
            _Fact('Minutes', recapNumber(year.total.inMinutes)),
            _Fact('Songs', recapNumber(year.songCount)),
            if (busy != null)
              _Fact(
                busy.isDay ? 'Biggest day' : 'Biggest month',
                busy.isDay
                    ? _dayText(busy.start)
                    : _months[busy.start.month - 1],
              ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      _Enter(
        3,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (year.topArtists.isNotEmpty)
              _Names('Top artists', [
                for (final a in year.topArtists.take(5)) a.name,
              ]),
            if (year.topArtists.isNotEmpty && year.topSongs.isNotEmpty)
              const SizedBox(width: 24),
            if (year.topSongs.isNotEmpty)
              _Names('Top songs', [
                for (final s in year.topSongs.take(5)) s.title,
              ]),
          ],
        ),
      ),
      const SizedBox(height: 32),
      const _Enter(6, child: _Text('See you next December.', size: 18)),
    ];
  }
}

/// Fades and slides its child in, [step] steps after the card came.
class _Enter extends StatelessWidget {
  const _Enter(this.step, {required this.child});

  final int step;
  final Widget child;

  static const Duration _step = Duration(milliseconds: 120);

  @override
  Widget build(BuildContext context) {
    final motion = Motion.of(context);
    if (motion.reduced) return child;
    final total = _step * step + motion.emphasized;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      curve: Interval(
        (_step * step).inMicroseconds / total.inMicroseconds,
        1,
        curve: Motion.standardCurve,
      ),
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 24 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

class _Text extends StatelessWidget {
  const _Text(this.text, {required this.size, this.weight = 500, this.lines});

  final String text;
  final double size;
  final int weight;
  final int? lines;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: TextAlign.center,
    maxLines: lines,
    overflow: lines == null ? null : TextOverflow.ellipsis,
    style: TextStyle(
      color: Theme.of(context).extension<SongiesColors>()!.text,
      fontSize: size,
      height: 1.15,
      fontWeight: FontWeight.values[weight ~/ 100 - 1],
    ),
  );
}

/// A number that counts up to [value].
class _Number extends StatelessWidget {
  const _Number(this.value, {required this.size});

  final int value;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: recapNumber(value),
    excludeSemantics: true,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.toDouble()),
        duration: Motion.of(context).reduced
            ? Duration.zero
            : const Duration(milliseconds: 1600),
        curve: Curves.easeOutQuart,
        builder: (_, v, _) =>
            _Text(recapNumber(v.round()), size: size, weight: 800),
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.rank,
    required this.art,
    required this.title,
    required this.detail,
  });

  final int rank;
  final Widget art;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).extension<SongiesColors>()!.text;
    Widget line(String s, double size, FontWeight weight) => Text(
      s,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: text, fontSize: size, fontWeight: weight),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(width: 36, child: line('$rank', 24, FontWeight.w800)),
          art,
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                line(title, 18, FontWeight.w700),
                if (detail.isNotEmpty) line(detail, 14, FontWeight.w500),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SongArt extends StatelessWidget {
  const _SongArt(this.song, {required this.size});

  final SongStat song;
  final double size;

  @override
  Widget build(BuildContext context) => ProfileArt(
    url: song.artworkRef == null ? song.coverUrl : null,
    artworkRef: song.artworkRef,
    seed: song.trackId,
    size: size,
  );
}

class _ArtistArt extends ConsumerWidget {
  const _ArtistArt(this.artist, {required this.size});

  final ArtistStat artist;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(artistPhotosChangesProvider);
    return ProfileArt(
      url: ref.watch(artistPhotosProvider).of(artist.name)?.photoUrl,
      artworkRef: artist.artworkRef,
      seed: artist.name,
      size: size,
      radius: size / 2,
    );
  }
}

/// A bar per month, the [busiest] one solid.
class _MonthBars extends StatelessWidget {
  const _MonthBars({required this.months, required this.busiest});

  final List<StatsBucket> months;
  final int busiest;

  static const double _height = 120;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).extension<SongiesColors>()!.text;
    final most = months.fold(1, (m, b) => math.max(m, b.heard.inSeconds));
    return ExcludeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final b in months)
            Expanded(
              child: Column(
                children: [
                  Container(
                    height: math.max(3, _height * b.heard.inSeconds / most),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: text.withValues(
                        alpha: b.start.month == busiest ? 1 : 0.35,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(height: 6),
                  _Text(_months[b.start.month - 1][0], size: 13),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      children: [
        _Text(label, size: 13),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: _Text(value, size: 24, weight: 800),
        ),
      ],
    ),
  );
}

class _Names extends StatelessWidget {
  const _Names(this.title, this.names);

  final String title;
  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).extension<SongiesColors>()!.text;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: text, fontSize: 13)),
          const SizedBox(height: 4),
          for (final (i, name) in names.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(
                '${i + 1}  $name',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: text,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
