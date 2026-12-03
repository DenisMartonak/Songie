import 'dart:math' show min;

import 'package:drift/drift.dart';

import '../core/fractional_index.dart';
import '../core/result.dart';
import '../core/text_normalize.dart';
import '../data/database.dart';
import '../data/db_guard.dart';
import '../data/sync_stamp.dart';
import '../data/throttled_watch.dart';
import 'favorites.dart';

/// The longest playlist name, in UTF-16 code units.
const maxPlaylistNameLength = 100;

/// One row of the playlist list.
class PlaylistSummary {
  const PlaylistSummary({
    required this.id,
    required this.name,
    required this.source,
    required this.trackCount,
    required this.durationMs,
    required this.coverRef,
    this.hasOwnCover = false,
    this.followed = false,
  });

  final String id;
  final String name;
  final String source;

  /// Followed from someone's share (read-only).
  final bool followed;

  /// Live entries whose track is not deleted.
  final int trackCount;
  final int durationMs;

  /// The playlist's own cover, else the first track's artwork.
  final String? coverRef;

  /// Whether [coverRef] is the playlist's own cover (picked by the user).
  final bool hasOwnCover;
}

/// One entry of a playlist together with its track.
class PlaylistTrack {
  const PlaylistTrack({
    required this.entryId,
    required this.track,
    required this.position,
    required this.status,
    required this.fileMissing,
  });

  final String entryId;
  final Track track;
  final String position;
  final String status;

  /// True when this device's local file for the track is marked missing.
  final bool fileMissing;
}

/// SQL: track `t` shows on this device. A local-library track does only
/// when this device has a LocalFiles row for it (in any state, so a file
/// that went missing here still shows with Locate); one from another device
/// whose file never came here is hidden. YouTube tracks always show.
const shownHereSql =
    "(t.source = 'yt' OR EXISTS "
    '(SELECT 1 FROM local_files lf WHERE lf.track_id = t.id))';

/// [shownHereSql] for a typed query over [tracks].
Expression<bool> shownHere(AppDatabase db, $TracksTable tracks) =>
    tracks.source.equals('yt') |
    existsQuery(
      db.selectOnly(db.localFiles)
        ..addColumns([db.localFiles.trackId])
        ..where(db.localFiles.trackId.equalsExp(tracks.id)),
    );

/// How often the playlist summaries re-run at most while writes keep coming
/// (a library scan writes a row per file).
const kPlaylistSummariesEvery = Duration(milliseconds: 250);

/// Live playlists with their entry count, total duration and cover, ordered
/// by name (case-insensitive). Shared by the playlist list and playlist search.
/// Entries hidden on this device ([shownHereSql]) count for nothing. Re-runs
/// at most once per [every] during a burst of writes.
Stream<List<PlaylistSummary>> watchPlaylistSummaries(
  AppDatabase db, {
  Duration every = kPlaylistSummariesEvery,
}) {
  const liveEntries =
      'FROM playlist_entries e JOIN tracks t ON t.id = e.track_id '
      'WHERE e.playlist_id = p.id AND e.deleted = 0 AND t.deleted = 0 '
      'AND $shownHereSql';
  final query = db.customSelect(
    'SELECT p.id, p.name, p.source, p.cover_ref, '
    '(p.follow_code IS NOT NULL) AS followed, '
    '(SELECT COUNT(*) $liveEntries) AS track_count, '
    '(SELECT COALESCE(SUM(t.duration_ms), 0) $liveEntries) AS duration_ms, '
    '(SELECT t.artwork_ref $liveEntries '
    'ORDER BY e.position, e.id LIMIT 1) AS first_artwork '
    'FROM playlists p WHERE p.deleted = 0',
    readsFrom: {db.playlists, db.playlistEntries, db.tracks, db.localFiles},
  );
  return throttledWatch(
    db,
    {db.playlists, db.playlistEntries, db.tracks, db.localFiles},
    query.get,
    every: every,
  ).map((rows) {
    final list = [
      for (final r in rows)
        PlaylistSummary(
          id: r.read<String>('id'),
          name: r.read<String>('name'),
          source: r.read<String>('source'),
          trackCount: r.read<int>('track_count'),
          durationMs: r.read<int>('duration_ms'),
          coverRef:
              r.readNullable<String>('cover_ref') ??
              r.readNullable<String>('first_artwork'),
          hasOwnCover: r.readNullable<String>('cover_ref') != null,
          followed: r.read<bool>('followed'),
        ),
    ];
    list.sort((a, b) {
      // The built-in Favorites is always first.
      final fav = (b.id == kFavoritesPlaylistId ? 1 : 0).compareTo(
        a.id == kFavoritesPlaylistId ? 1 : 0,
      );
      if (fav != 0) return fav;
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0 ? byName : a.id.compareTo(b.id);
    });
    return list;
  });
}

/// The only writer of playlist data. Every write stamps sync metadata
/// (`clock`, `originDevice`, `localSeq`) with one [SyncStamp.next] per row and
/// runs in a single transaction.
class LibraryRepository {
  LibraryRepository(this._db, this._stamp);

  final AppDatabase _db;
  final SyncStamp _stamp;

  Stream<List<PlaylistSummary>> watchPlaylists() => watchPlaylistSummaries(_db);

  /// The scanned music folders, by path.
  Stream<List<LibraryFolder>> watchFolders() => (_db.select(
    _db.libraryFolders,
  )..orderBy([(f) => OrderingTerm.asc(f.path)])).watch();

  /// Forgets a music folder. Its tracks stay in the library. The table is
  /// device-local (not synced), so the row is deleted outright.
  Future<void> removeFolder(String path) =>
      (_db.delete(_db.libraryFolders)..where((f) => f.path.equals(path))).go();

  /// The playlist's entries in order, without those hidden on this device
  /// (see [shownHereSql]); play-all and shuffle queue exactly these.
  Stream<List<PlaylistTrack>> watchPlaylistTracks(String playlistId) {
    final query =
        _db.select(_db.playlistEntries).join([
            innerJoin(
              _db.tracks,
              _db.tracks.id.equalsExp(_db.playlistEntries.trackId),
            ),
            leftOuterJoin(
              _db.localFiles,
              _db.localFiles.trackId.equalsExp(_db.playlistEntries.trackId),
            ),
          ])
          ..where(
            _db.playlistEntries.playlistId.equals(playlistId) &
                _db.playlistEntries.deleted.equals(false) &
                _db.tracks.deleted.equals(false) &
                // The left join already holds the track's LocalFiles row.
                (_db.tracks.source.equals('yt') |
                    _db.localFiles.trackId.isNotNull()),
          )
          ..orderBy([
            OrderingTerm.asc(_db.playlistEntries.position),
            OrderingTerm.asc(_db.playlistEntries.id),
          ]);
    return query.watch().map((rows) {
      return [
        for (final r in rows)
          PlaylistTrack(
            entryId: r.readTable(_db.playlistEntries).id,
            track: r.readTable(_db.tracks),
            position: r.readTable(_db.playlistEntries).position,
            status: r.readTable(_db.playlistEntries).status,
            // Only local-library tracks can be "missing"; a YouTube track
            // without a finished download simply streams.
            fileMissing:
                r.readTable(_db.tracks).source != 'yt' &&
                r.readTableOrNull(_db.localFiles)?.state == 'missing',
          ),
      ];
    });
  }

  /// A followed playlist (playlist sharing) changes only from its owner's.
  static Result<T> _readOnly<T>() => const Err(
    Failure(FailureKind.readOnly, "A followed playlist can't be changed"),
  );

  /// Whether playlist [id] is followed (read-only).
  Future<bool> _followed(String id) async {
    final p = await _livePlaylist(id);
    return p != null && p.followCode != null;
  }

  /// Whether entry [entryId] belongs to a followed playlist.
  Future<bool> _entryFollowed(String entryId) async {
    final e = await _liveEntry(entryId);
    return e != null && await _followed(e.playlistId);
  }

  static Result<T> _builtIn<T>() => const Err(
    Failure(FailureKind.invalidInput, "Favorites can't be renamed or deleted"),
  );

  Future<Result<String>> createPlaylist(String name) async {
    final clean = _cleanName(name);
    if (clean == null) return _badName<String>();
    return guardDb(_db, () async {
      final stamp = await _stamp.next();
      await _db
          .into(_db.playlists)
          .insert(
            PlaylistsCompanion.insert(
              id: stamp.id,
              clock: stamp.clock,
              originDevice: stamp.originDevice,
              localSeq: stamp.localSeq,
              name: clean,
              source: 'local',
            ),
          );
      return Ok(stamp.id);
    });
  }

  Future<Result<void>> renamePlaylist(String id, String name) async {
    if (id == kFavoritesPlaylistId) return _builtIn<void>();
    final clean = _cleanName(name);
    if (clean == null) return _badName<void>();
    return guardDb(_db, () async {
      if (await _livePlaylist(id) == null) return _notFound('playlist $id');
      if (await _followed(id)) return _readOnly<void>();
      final stamp = await _stamp.next(id: id);
      await (_db.update(_db.playlists)..where((p) => p.id.equals(id))).write(
        PlaylistsCompanion(
          name: Value(clean),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// Gives the playlist its own cover (an art cache ref), or with null goes
  /// back to the first song's artwork. Syncs like any other playlist edit.
  Future<Result<void>> setPlaylistCover(String id, String? coverRef) {
    return guardDb(_db, () async {
      if (await _livePlaylist(id) == null) return _notFound('playlist $id');
      if (await _followed(id)) return _readOnly<void>();
      final stamp = await _stamp.next(id: id);
      await (_db.update(_db.playlists)..where((p) => p.id.equals(id))).write(
        PlaylistsCompanion(
          coverRef: Value(coverRef),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// Tombstones the playlist and all its live entries, each with its own stamp.
  Future<Result<void>> deletePlaylist(String id) {
    if (id == kFavoritesPlaylistId) return Future.value(_builtIn<void>());
    return guardDb(_db, () async {
      if (await _livePlaylist(id) == null) return _notFound('playlist $id');
      final entryIds =
          await (_db.selectOnly(_db.playlistEntries)
                ..addColumns([_db.playlistEntries.id])
                ..where(
                  _db.playlistEntries.playlistId.equals(id) &
                      _db.playlistEntries.deleted.equals(false),
                ))
              .map((r) => r.read(_db.playlistEntries.id)!)
              .get();
      for (final entryId in entryIds) {
        await _tombstoneEntry(entryId);
      }
      final stamp = await _stamp.next(id: id);
      await (_db.update(_db.playlists)..where((p) => p.id.equals(id))).write(
        PlaylistsCompanion(
          deleted: const Value(true),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// Appends [trackIds] (duplicates allowed) after the playlist's last entry.
  Future<Result<void>> addTracks(String playlistId, List<String> trackIds) {
    return guardDb(_db, () async {
      if (await _livePlaylist(playlistId) == null) {
        return _notFound('playlist $playlistId');
      }
      if (await _followed(playlistId)) return _readOnly<void>();
      if (trackIds.isEmpty) return const Ok(null);

      final wanted = trackIds.toSet();
      final found =
          await (_db.selectOnly(_db.tracks)
                ..addColumns([_db.tracks.id])
                ..where(
                  _db.tracks.id.isIn(wanted) & _db.tracks.deleted.equals(false),
                ))
              .map((r) => r.read(_db.tracks.id)!)
              .get();
      final unknown = wanted.difference(found.toSet());
      if (unknown.isNotEmpty) {
        return _notFound('track ${unknown.first}');
      }

      final last =
          await (_db.select(_db.playlistEntries)
                ..where(
                  (e) =>
                      e.playlistId.equals(playlistId) & e.deleted.equals(false),
                )
                ..orderBy([
                  (e) => OrderingTerm.desc(e.position),
                  (e) => OrderingTerm.desc(e.id),
                ])
                ..limit(1))
              .getSingleOrNull();
      final positions = nKeysBetween(last?.position, null, trackIds.length);
      final now = DateTime.now();
      for (var i = 0; i < trackIds.length; i++) {
        final stamp = await _stamp.next();
        await _db
            .into(_db.playlistEntries)
            .insert(
              PlaylistEntriesCompanion.insert(
                id: stamp.id,
                clock: stamp.clock,
                originDevice: stamp.originDevice,
                localSeq: stamp.localSeq,
                playlistId: playlistId,
                trackId: trackIds[i],
                position: positions[i],
                addedAt: now,
              ),
            );
      }
      return const Ok(null);
    });
  }

  /// Moves [entryId] between [afterEntryId] (null = start) and
  /// [beforeEntryId] (null = end). Only the moved row is written.
  Future<Result<void>> moveEntry(
    String entryId, {
    String? afterEntryId,
    String? beforeEntryId,
  }) {
    return guardDb(_db, () async {
      final entry = await _liveEntry(entryId);
      if (entry == null) return _notFound('entry $entryId');
      if (await _followed(entry.playlistId)) return _readOnly<void>();

      Future<Result<String?>> neighbourPosition(String? id) async {
        if (id == null) return const Ok(null);
        final n = id == entryId ? null : await _liveEntry(id);
        if (n == null || n.playlistId != entry.playlistId) {
          return Err(
            Failure(
              FailureKind.invalidInput,
              'Entry $id is not another live entry of the same playlist',
            ),
          );
        }
        return Ok(n.position);
      }

      final after = await neighbourPosition(afterEntryId);
      if (after case Err(:final failure)) return Err(failure);
      final before = await neighbourPosition(beforeEntryId);
      if (before case Err(:final failure)) return Err(failure);

      final String position;
      try {
        position = keyBetween(
          (after as Ok<String?>).value,
          (before as Ok<String?>).value,
        );
      } on ArgumentError {
        return const Err(
          Failure(
            FailureKind.invalidInput,
            'Neighbouring entries are not in ascending order',
          ),
        );
      }

      final stamp = await _stamp.next(id: entryId);
      await (_db.update(
        _db.playlistEntries,
      )..where((e) => e.id.equals(entryId))).write(
        PlaylistEntriesCompanion(
          position: Value(position),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// Removes every copy of [trackId] from [playlistId]; how many were
  /// removed (0 when it held none). A followed playlist is read-only.
  Future<Result<int>> removeTrack(String playlistId, String trackId) {
    return guardDb(_db, () async {
      if (await _livePlaylist(playlistId) == null) {
        return _notFound('playlist $playlistId');
      }
      if (await _followed(playlistId)) return _readOnly<int>();
      final ids =
          await (_db.selectOnly(_db.playlistEntries)
                ..addColumns([_db.playlistEntries.id])
                ..where(
                  _db.playlistEntries.playlistId.equals(playlistId) &
                      _db.playlistEntries.trackId.equals(trackId) &
                      _db.playlistEntries.deleted.equals(false),
                ))
              .map((r) => r.read(_db.playlistEntries.id)!)
              .get();
      for (final id in ids) {
        await _tombstoneEntry(id);
      }
      return Ok(ids.length);
    });
  }

  Future<Result<void>> removeEntry(String entryId) {
    return guardDb(_db, () async {
      if (await _liveEntry(entryId) == null) return _notFound('entry $entryId');
      if (await _entryFollowed(entryId)) return _readOnly<void>();
      await _tombstoneEntry(entryId);
      return const Ok(null);
    });
  }

  /// Removes [entryIds] from [playlistId], all or none; the ids removed (an
  /// entry already gone is skipped), for [restoreEntries].
  Future<Result<List<String>>> removeEntries(
    String playlistId,
    List<String> entryIds,
  ) {
    return guardDb(_db, () async {
      if (await _livePlaylist(playlistId) == null) {
        return _notFound('playlist $playlistId');
      }
      if (await _followed(playlistId)) return _readOnly<List<String>>();
      final removed = <String>[];
      for (final id in entryIds) {
        final entry = await _liveEntry(id);
        if (entry == null || entry.playlistId != playlistId) continue;
        await _tombstoneEntry(id);
        removed.add(id);
      }
      return Ok(removed);
    });
  }

  /// Undoes [removeEntries]: the same entries, where they were. Their newer
  /// stamps bring them back on the other devices too.
  Future<Result<void>> restoreEntries(
    String playlistId,
    List<String> entryIds,
  ) {
    return guardDb(_db, () async {
      if (await _livePlaylist(playlistId) == null) {
        return _notFound('playlist $playlistId');
      }
      if (await _followed(playlistId)) return _readOnly<void>();
      for (final id in entryIds) {
        final stamp = await _stamp.next(id: id);
        await (_db.update(_db.playlistEntries)..where(
              (e) =>
                  e.id.equals(id) &
                  e.playlistId.equals(playlistId) &
                  e.deleted.equals(true),
            ))
            .write(
              PlaylistEntriesCompanion(
                deleted: const Value(false),
                clock: Value(stamp.clock),
                originDevice: Value(stamp.originDevice),
                localSeq: Value(stamp.localSeq),
              ),
            );
      }
      return const Ok(null);
    });
  }

  /// Marks a (possibly `removed_on_yt`) entry as kept: sync will never flag
  /// it again. Sets `status='active'` and `kept=true`.
  Future<Result<void>> keepEntry(String entryId) {
    return guardDb(_db, () async {
      if (await _liveEntry(entryId) == null) return _notFound('entry $entryId');
      if (await _entryFollowed(entryId)) return _readOnly<void>();
      final stamp = await _stamp.next(id: entryId);
      await (_db.update(
        _db.playlistEntries,
      )..where((e) => e.id.equals(entryId))).write(
        PlaylistEntriesCompanion(
          status: const Value('active'),
          kept: const Value(true),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  // --- playlist sharing ------------------------------------------------------

  /// Marks this account's playlist [id] as shared under [code] (null: not
  /// shared any more). Its owner can still edit it.
  Future<Result<void>> setShareCode(String id, String? code) {
    return guardDb(_db, () async {
      if (await _livePlaylist(id) == null) return _notFound('playlist $id');
      final stamp = await _stamp.next(id: id);
      await (_db.update(_db.playlists)..where((p) => p.id.equals(id))).write(
        PlaylistsCompanion(
          shareCode: Value(code),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// A new, empty playlist following the share [code] by [owner]; its songs
  /// come with [applySnapshot].
  Future<Result<String>> createFollowedPlaylist({
    required String code,
    required String name,
    required String owner,
  }) {
    final clean = _cleanName(name) ?? 'Shared playlist';
    return guardDb(_db, () async {
      final stamp = await _stamp.next();
      await _db
          .into(_db.playlists)
          .insert(
            PlaylistsCompanion.insert(
              id: stamp.id,
              clock: stamp.clock,
              originDevice: stamp.originDevice,
              localSeq: stamp.localSeq,
              name: clean,
              source: 'local',
              followCode: Value(code),
              followOwner: Value(owner),
            ),
          );
      return Ok(stamp.id);
    });
  }

  /// Makes followed playlist [id] the owner's snapshot: its name, and
  /// [trackIds] in order (replacing its entries), as of [updatedAt].
  Future<Result<void>> applySnapshot(
    String id, {
    required String name,
    required List<String> trackIds,
    required DateTime updatedAt,
  }) {
    return guardDb(_db, () async {
      final p = await _livePlaylist(id);
      if (p == null) return _notFound('playlist $id');
      final current =
          await (_db.select(_db.playlistEntries)
                ..where(
                  (e) => e.playlistId.equals(id) & e.deleted.equals(false),
                )
                ..orderBy([
                  (e) => OrderingTerm.asc(e.position),
                  (e) => OrderingTerm.asc(e.id),
                ]))
              .get();
      final same =
          current.length == trackIds.length &&
          [
            for (var i = 0; i < trackIds.length; i++)
              current[i].trackId == trackIds[i],
          ].every((x) => x);
      if (!same) {
        // Entry ids come from the playlist and the song list, so every
        // device of the follower that applies the same snapshot writes the
        // same rows (sync then has nothing to double), and a list that comes
        // back revives its old rows.
        final listKey = _fnv64('$id\n${trackIds.join('\n')}');
        final wanted = {
          for (var i = 0; i < trackIds.length; i++) 'f-$id-$listKey-$i',
        };
        for (final e in current) {
          if (!wanted.contains(e.id)) await _tombstoneEntry(e.id);
        }
        final positions = nKeysBetween(null, null, trackIds.length);
        final now = DateTime.now();
        for (var i = 0; i < trackIds.length; i++) {
          final entryId = 'f-$id-$listKey-$i';
          final stamp = await _stamp.next(id: entryId);
          await _db
              .into(_db.playlistEntries)
              .insertOnConflictUpdate(
                PlaylistEntriesCompanion.insert(
                  id: entryId,
                  clock: stamp.clock,
                  originDevice: stamp.originDevice,
                  localSeq: stamp.localSeq,
                  playlistId: id,
                  trackId: trackIds[i],
                  position: positions[i],
                  addedAt: now,
                  deleted: const Value(false),
                ),
              );
        }
      }
      final stamp = await _stamp.next(id: id);
      await (_db.update(_db.playlists)..where((p) => p.id.equals(id))).write(
        PlaylistsCompanion(
          name: Value(_cleanName(name) ?? p.name),
          followUpdatedAt: Value(updatedAt),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// The owner stopped sharing followed playlist [id]: it keeps its songs
  /// and becomes the follower's own (editable) playlist.
  Future<Result<void>> endFollow(String id) {
    return guardDb(_db, () async {
      if (await _livePlaylist(id) == null) return _notFound('playlist $id');
      final stamp = await _stamp.next(id: id);
      await (_db.update(_db.playlists)..where((p) => p.id.equals(id))).write(
        PlaylistsCompanion(
          followCode: const Value(null),
          followEnded: const Value(true),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// The live playlist [id], or null.
  Future<Playlist?> playlistById(String id) => _livePlaylist(id);

  /// This account's shared playlists, as they change.
  Stream<List<Playlist>> watchSharedPlaylists() => (_db.select(
    _db.playlists,
  )..where((p) => p.shareCode.isNotNull() & p.deleted.equals(false))).watch();

  /// This account's live playlist shared under [code], if any.
  Future<Playlist?> playlistBySharedCode(String code) =>
      (_db.select(_db.playlists)
            ..where((p) => p.shareCode.equals(code) & p.deleted.equals(false))
            ..limit(1))
          .getSingleOrNull();

  /// Deleted playlists that were still shared (deleted here, on another
  /// device, or merged away by sync): their shares must stop.
  Future<List<Playlist>> deletedSharedPlaylists() => (_db.select(
    _db.playlists,
  )..where((p) => p.shareCode.isNotNull() & p.deleted.equals(true))).get();

  /// Forgets a deleted playlist's share code once its share has stopped.
  Future<void> forgetShareCode(String id) async {
    final stamp = await _stamp.next(id: id);
    await (_db.update(_db.playlists)..where((p) => p.id.equals(id))).write(
      PlaylistsCompanion(
        shareCode: const Value(null),
        clock: Value(stamp.clock),
        originDevice: Value(stamp.originDevice),
        localSeq: Value(stamp.localSeq),
      ),
    );
  }

  /// The live playlists followed from someone's share.
  Future<List<Playlist>> followedPlaylists() => (_db.select(
    _db.playlists,
  )..where((p) => p.followCode.isNotNull() & p.deleted.equals(false))).get();

  /// The live playlist [id] and its later changes (null once deleted).
  Stream<Playlist?> watchPlaylist(String id) {
    return (_db.select(_db.playlists)
          ..where((p) => p.id.equals(id) & p.deleted.equals(false)))
        .watchSingleOrNull();
  }

  /// The live YouTube playlist imported from [canonicalUrl], if any.
  Future<Playlist?> findPlaylistByYtUrl(String canonicalUrl) {
    return (_db.select(_db.playlists)
          ..where(
            (p) =>
                p.ytPlaylistUrl.equals(canonicalUrl) &
                p.source.equals('yt') &
                p.deleted.equals(false),
          )
          ..limit(1))
        .getSingleOrNull();
  }

  /// Points [entryId] at a different track (e.g. after the user located a
  /// moved file). Err(notFound) for an unknown or deleted entry or track.
  Future<Result<void>> replaceEntryTrack(String entryId, String trackId) {
    return guardDb(_db, () async {
      if (await _liveEntry(entryId) == null) return _notFound('entry $entryId');
      if (await _entryFollowed(entryId)) return _readOnly<void>();
      if (await trackById(trackId) == null) return _notFound('track $trackId');
      final stamp = await _stamp.next(id: entryId);
      await (_db.update(
        _db.playlistEntries,
      )..where((e) => e.id.equals(entryId))).write(
        PlaylistEntriesCompanion(
          trackId: Value(trackId),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// Updates rough metadata of a track (e.g. from a resolved stream). Only
  /// non-null fields that differ from the stored value are written, stamped;
  /// nothing is written (and no stamp issued) when nothing changed.
  Future<Result<void>> updateTrackMetadata(
    String trackId, {
    String? title,
    String? artist,
    String? album,
    int? durationMs,
  }) {
    return guardDb(_db, () async {
      final t = await trackById(trackId);
      if (t == null) return _notFound('track $trackId');
      final newTitle = title != null && title != t.title ? title : null;
      final newArtist = artist != null && artist != t.artist ? artist : null;
      final newAlbum = album != null && album != t.album ? album : null;
      final newDuration = durationMs != null && durationMs != t.durationMs
          ? durationMs
          : null;
      if (newTitle == null &&
          newArtist == null &&
          newAlbum == null &&
          newDuration == null) {
        return const Ok(null);
      }
      final stamp = await _stamp.next(id: trackId);
      await (_db.update(_db.tracks)..where((r) => r.id.equals(trackId))).write(
        TracksCompanion(
          title: Value.absentIfNull(newTitle),
          artist: Value.absentIfNull(newArtist),
          album: Value.absentIfNull(newAlbum),
          durationMs: Value.absentIfNull(newDuration),
          searchText: newTitle != null || newArtist != null
              ? Value(
                  normalizeForSearch(
                    '${newTitle ?? t.title} ${newArtist ?? t.artist}',
                  ),
                )
              : const Value.absent(),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// Flags a track as unplayable (e.g. a YouTube video that is gone). Stamped;
  /// a no-op when it is already flagged.
  Future<Result<void>> markUnavailable(String trackId) {
    return guardDb(_db, () async {
      final t = await trackById(trackId);
      if (t == null) return _notFound('track $trackId');
      if (t.unavailable) return const Ok(null);
      final stamp = await _stamp.next(id: trackId);
      await (_db.update(_db.tracks)..where((r) => r.id.equals(trackId))).write(
        TracksCompanion(
          unavailable: const Value(true),
          clock: Value(stamp.clock),
          originDevice: Value(stamp.originDevice),
          localSeq: Value(stamp.localSeq),
        ),
      );
      return const Ok(null);
    });
  }

  /// Unflags every YouTube track marked unavailable, each stamped like
  /// [markUnavailable], so each is checked once more on its next play (songs
  /// flagged before age-restricted ones had their own error). Returns how
  /// many were unflagged.
  Future<Result<int>> clearUnavailableYtTracks() {
    return guardDb(_db, () async {
      final flagged =
          await (_db.select(_db.tracks)..where(
                (t) => t.source.equals('yt') & t.unavailable.equals(true),
              ))
              .get();
      for (final t in flagged) {
        final stamp = await _stamp.next(id: t.id);
        await (_db.update(_db.tracks)..where((r) => r.id.equals(t.id))).write(
          TracksCompanion(
            unavailable: const Value(false),
            clock: Value(stamp.clock),
            originDevice: Value(stamp.originDevice),
            localSeq: Value(stamp.localSeq),
          ),
        );
      }
      return Ok(flagged.length);
    });
  }

  /// The ids of the live playlists that hold [trackId] now (Favorites
  /// included when it is starred).
  Future<Set<String>> playlistIdsContaining(String trackId) async {
    final e = _db.playlistEntries;
    final p = _db.playlists;
    final rows =
        await (_db.selectOnly(e).join([
                innerJoin(p, p.id.equalsExp(e.playlistId)),
              ])
              ..addColumns([e.playlistId])
              ..where(
                e.trackId.equals(trackId) &
                    e.deleted.equals(false) &
                    p.deleted.equals(false),
              ))
            .map((r) => r.read(e.playlistId)!)
            .get();
    return rows.toSet();
  }

  /// The ids of the tracks [playlistId] holds now (removed entries left out).
  Future<Set<String>> trackIdsIn(String playlistId) async {
    final rows =
        await (_db.selectOnly(_db.playlistEntries)
              ..addColumns([_db.playlistEntries.trackId])
              ..where(
                _db.playlistEntries.playlistId.equals(playlistId) &
                    _db.playlistEntries.deleted.equals(false),
              ))
            .map((r) => r.read(_db.playlistEntries.trackId)!)
            .get();
    return rows.toSet();
  }

  Future<Track?> trackById(String id) {
    return (_db.select(_db.tracks)
          ..where((t) => t.id.equals(id) & t.deleted.equals(false)))
        .getSingleOrNull();
  }

  /// The live (not deleted) rows among [ids], by id; unknown ids are absent.
  Future<Map<String, Track>> tracksByIds(List<String> ids) async {
    final want = ids.toSet().toList();
    final out = <String, Track>{};
    // Chunked to stay well under SQLite's bound-variable limit.
    for (var i = 0; i < want.length; i += 500) {
      final chunk = want.sublist(i, min(i + 500, want.length));
      final rows = await (_db.select(
        _db.tracks,
      )..where((t) => t.id.isIn(chunk) & t.deleted.equals(false))).get();
      for (final t in rows) {
        out[t.id] = t;
      }
    }
    return out;
  }

  // --- helpers -------------------------------------------------------------

  Future<Playlist?> _livePlaylist(String id) {
    return (_db.select(_db.playlists)
          ..where((p) => p.id.equals(id) & p.deleted.equals(false)))
        .getSingleOrNull();
  }

  Future<PlaylistEntry?> _liveEntry(String id) {
    return (_db.select(_db.playlistEntries)
          ..where((e) => e.id.equals(id) & e.deleted.equals(false)))
        .getSingleOrNull();
  }

  Future<void> _tombstoneEntry(String entryId) async {
    final stamp = await _stamp.next(id: entryId);
    await (_db.update(
      _db.playlistEntries,
    )..where((e) => e.id.equals(entryId))).write(
      PlaylistEntriesCompanion(
        deleted: const Value(true),
        clock: Value(stamp.clock),
        originDevice: Value(stamp.originDevice),
        localSeq: Value(stamp.localSeq),
      ),
    );
  }

  /// Trimmed name, or null when it is not 1-100 characters.
  String? _cleanName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > maxPlaylistNameLength) return null;
    return trimmed;
  }

  Err<T> _badName<T>() => Err(
    const Failure(
      FailureKind.invalidInput,
      'Playlist name must be 1-$maxPlaylistNameLength characters',
    ),
  );

  Err<T> _notFound<T>(String what) =>
      Err(Failure(FailureKind.notFound, 'No such $what'));
}

/// Playlist sharing on a playlist row.
extension PlaylistSharingX on Playlist {
  /// Followed from someone's share: read-only, updated from theirs.
  bool get isFollowed => followCode != null;
}

/// FNV-1a, 64 bits, as hex: a stable hash (not `hashCode`, which may change
/// between runs) for ids every device must agree on. Native ints are 64-bit
/// and wrap on overflow, which is what the hash wants.
String _fnv64(String s) {
  var hash = 0xcbf29ce484222325;
  for (final unit in s.codeUnits) {
    hash = (hash ^ unit) * 0x100000001b3;
  }
  return hash.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}
