import 'package:flutter_test/flutter_test.dart';
import 'package:songies/data/database.dart';
import 'package:songies/library/library_repository.dart';
import 'package:songies/ui/playlist/playlist_view.dart';

PlaylistTrack row(
  String id, {
  String title = 'T',
  String artist = 'A',
  String? album,
  int durationMs = 0,
}) => PlaylistTrack(
  entryId: 'e$id',
  position: id,
  status: 'ok',
  fileMissing: false,
  track: Track(
    id: id,
    clock: '0000000000001-00000-dev',
    originDevice: 'dev',
    deleted: false,
    unavailable: false,
    localSeq: 1,
    source: 'local',
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    searchText: '',
  ),
);

List<String> ids(List<PlaylistTrack> rows) => [
  for (final r in rows) r.track.id,
];

void main() {
  final rows = [
    row('1', title: 'beta', artist: 'Zed', durationMs: 300000),
    row('2', title: 'Álpha', artist: 'Beyoncé', durationMs: 100000),
    row('3', title: 'gamma', artist: 'Mo', album: 'Blue', durationMs: 200000),
  ];

  test('Default keeps the order added', () {
    expect(ids(playlistView(rows, PlaylistSort.added, '')), ['1', '2', '3']);
  });

  test('Title sorts ignoring case and accents', () {
    expect(ids(playlistView(rows, PlaylistSort.title, '')), ['2', '1', '3']);
  });

  test('Duration sorts shortest first', () {
    expect(ids(playlistView(rows, PlaylistSort.duration, '')), ['2', '3', '1']);
  });

  test('search matches title, artist or album, ignoring accents', () {
    expect(ids(playlistView(rows, PlaylistSort.added, 'beyonce')), ['2']);
    expect(ids(playlistView(rows, PlaylistSort.added, 'BLUE')), ['3']);
    expect(ids(playlistView(rows, PlaylistSort.added, 'a')), ['1', '2', '3']);
    expect(playlistView(rows, PlaylistSort.added, 'nothing'), isEmpty);
  });

  test('search and sort combine', () {
    expect(ids(playlistView(rows, PlaylistSort.duration, 'ta')), ['1']);
    expect(
      ids(playlistView(rows, PlaylistSort.duration, 'm')),
      ['3'], // gamma by Mo
    );
  });

  test('a blank query keeps every row', () {
    expect(playlistView(rows, PlaylistSort.added, '   '), hasLength(3));
  });

  test('descending turns each order around', () {
    List<String> desc(PlaylistSort sort) =>
        ids(playlistView(rows, sort, '', descending: true));
    expect(desc(PlaylistSort.added), ['3', '2', '1']);
    expect(desc(PlaylistSort.title), ['3', '1', '2']);
    expect(desc(PlaylistSort.duration), ['1', '3', '2']);
  });

  test('ties keep the order added, descending too', () {
    final same = [row('1'), row('2'), row('3')];
    expect(ids(playlistView(same, PlaylistSort.title, '', descending: true)), [
      '1',
      '2',
      '3',
    ]);
  });

  test('orders are stored and read back; a 1.7.0 name is ascending', () {
    for (final sort in PlaylistSort.values) {
      for (final descending in [false, true]) {
        final order = (sort: sort, descending: descending);
        expect(playlistOrderFrom(storedPlaylistOrder(order)), order);
      }
    }
    expect(storedPlaylistOrder(defaultPlaylistOrder), isNull);
    expect(playlistOrderFrom('title'), (
      sort: PlaylistSort.title,
      descending: false,
    ));
    expect(playlistOrderFrom(null), defaultPlaylistOrder);
    expect(playlistOrderFrom('bogus'), defaultPlaylistOrder);
    expect(playlistOrderFrom('bogus:desc'), defaultPlaylistOrder);
  });

  test('count and length texts', () {
    expect(playlistCountText(1), '1 song');
    expect(playlistCountText(12), '12 songs');
    expect(playlistLengthText(0), '0 min');
    expect(playlistLengthText(45000), '45 sec');
    expect(playlistLengthText(10 * 60000 + 5000), '10 min');
    expect(playlistLengthText(66 * 60000), '1 h 6 min');
    expect(playlistLengthText(120 * 60000), '2 h 0 min');
  });
}
