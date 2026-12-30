import 'package:drift/drift.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/db/app_database.dart' as rowdb;
import 'package:wplayer/domain/models/track.dart';

/// 曲库仓库：曲库索引的读写与查询。行类型统一映射为领域 [Track]。
/// 同时负责我的歌单（playlists / playlist_tracks）、最近播放（recent_plays）、
/// 播放队列快照（player_states）、键值设置（app_settings）与已授权 SAF 目录（saf_folders）。
class LibraryRepository {
  LibraryRepository(this.db);

  final AppDatabase db;

  /// 按路径 upsert 曲目：路径已存在时原地 UPDATE（保留原主键 id），不存在时 INSERT。
  ///
  /// 旧实现“先删后插”会导致每次重新扫描曲目 id 变化，使我的歌单、最近播放、
  /// 播放队列快照与正在播放的当前曲目全部失效；这里改为保留 id 的更新。
  Future<int> upsertTracks(List<TracksCompanion> rows) async {
    if (rows.isEmpty) return 0;
    await db.transaction(() async {
      for (final row in rows) {
        final path = row.path.present ? row.path.value : null;
        if (path == null || path.isEmpty) {
          await db.into(db.tracks).insert(row);
          continue;
        }
        final updated = await (db.update(db.tracks)..where((t) => t.path.equals(path))).write(row);
        if (updated == 0) {
          await db.into(db.tracks).insert(row);
        }
      }
    });
    return rows.length;
  }

  Future<List<Track>> allTracks() async {
    final rows = await (db.select(db.tracks)
          ..orderBy([
            (t) => OrderingTerm.asc(t.albumId),
            (t) => OrderingTerm.asc(t.discNumber),
            (t) => OrderingTerm.asc(t.trackNumber),
            (t) => OrderingTerm.asc(t.title),
          ]))
        .get();
    return rows.map(_toTrack).toList(growable: false);
  }

  /// 分页取曲目（列表懒加载/分页用），排序与 [allTracks] 一致。
  Future<List<Track>> tracksPage({required int limit, int offset = 0}) async {
    final rows = await (db.select(db.tracks)
          ..orderBy([
            (t) => OrderingTerm.asc(t.albumId),
            (t) => OrderingTerm.asc(t.discNumber),
            (t) => OrderingTerm.asc(t.trackNumber),
            (t) => OrderingTerm.asc(t.title),
          ])
          ..limit(limit, offset: offset))
        .get();
    return rows.map(_toTrack).toList(growable: false);
  }

  Future<List<Track>> tracksByAlbum(int albumId) async {
    final rows = await (db.select(db.tracks)
          ..where((t) => t.albumId.equals(albumId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.discNumber),
            (t) => OrderingTerm.asc(t.trackNumber),
            (t) => OrderingTerm.asc(t.title),
          ]))
        .get();
    return rows.map(_toTrack).toList(growable: false);
  }

  /// 按歌手名查询曲目（同时匹配曲目歌手与专辑歌手；按专辑 / 曲目号 / 标题排序）。
  Future<List<Track>> tracksByArtist(String artist) async {
    final rows = await (db.select(db.tracks)
          ..where((t) => t.artist.equals(artist) | t.albumArtist.equals(artist))
          ..orderBy([
            (t) => OrderingTerm.asc(t.albumId),
            (t) => OrderingTerm.asc(t.discNumber),
            (t) => OrderingTerm.asc(t.trackNumber),
            (t) => OrderingTerm.asc(t.title),
          ]))
        .get();
    return rows.map(_toTrack).toList(growable: false);
  }

  /// 按一组 id 批量取曲目（队列恢复 / 最近播放用），返回 id -> Track。
  Future<Map<int, Track>> tracksByIds(Iterable<int> ids) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return const {};
    final rows = await (db.select(db.tracks)..where((t) => t.id.isIn(list))).get();
    return {for (final t in rows) t.id: _toTrack(t)};
  }

  /// 最近播放：按 playedAt 倒序，同一曲目只保留最新一条。
  Future<List<Track>> recentTracks({int limit = 50}) async {
    final rows = await (db.select(db.recentPlays)
          ..orderBy([
            (r) => OrderingTerm.desc(r.playedAt),
            (r) => OrderingTerm.desc(r.id),
          ]))
        .get();
    final ids = <int>[];
    for (final r in rows) {
      if (ids.length >= limit) break;
      if (!ids.contains(r.trackId)) ids.add(r.trackId);
    }
    if (ids.isEmpty) return const [];
    final rowsTracks = await (db.select(db.tracks)..where((t) => t.id.isIn(ids))).get();
    final byId = {for (final t in rowsTracks) t.id: _toTrack(t)};
    return [for (final id in ids) ?byId[id]];
  }

  /// 记录一次播放：同一曲目只保留最新记录（删除旧行后插入新行），
  /// 避免最近我的歌单出现重复曲目，也让倒序查询始终反映最后播放时间。
  Future<void> markPlayed(int trackId, {DateTime? at}) async {
    final playedAt = (at ?? DateTime.now()).millisecondsSinceEpoch;
    await db.transaction(() async {
      await (db.delete(db.recentPlays)..where((r) => r.trackId.equals(trackId))).go();
      await db.into(db.recentPlays).insert(
            RecentPlaysCompanion.insert(trackId: trackId, playedAt: playedAt),
          );
    });
  }

  /// 清空最近播放。
  Future<void> clearRecent() async {
    await db.delete(db.recentPlays).go();
  }

  /// 从最近播放中移除一批曲目（不删除曲库/本地文件）。
  Future<int> removeRecentTracks(Iterable<int> ids) async {
    final list = {for (final id in ids) if (id > 0) id}.toList();
    if (list.isEmpty) return 0;
    return (db.delete(db.recentPlays)..where((r) => r.trackId.isIn(list))).go();
  }

  // ------------------------------------------------------------ 喜欢 / 评分 / 书签

  /// 设置一批曲目的“喜欢”状态，返回受影响行数。
  Future<int> setLiked(Iterable<int> ids, bool liked) async {
    final list = [for (final id in ids) if (id > 0) id];
    if (list.isEmpty) return 0;
    return (db.update(db.tracks)..where((t) => t.id.isIn(list)))
        .write(TracksCompanion(liked: Value(liked)));
  }

  /// 设置单首曲目的星级评分（0..5）。
  Future<void> setRating(int id, int rating) async {
    if (id <= 0) return;
    await (db.update(db.tracks)..where((t) => t.id.equals(id)))
        .write(TracksCompanion(rating: Value(rating.clamp(0, 5))));
  }

  /// 设置一批曲目的书签进度（毫秒；0 表示清除书签），返回受影响行数。
  Future<int> setBookmark(Iterable<int> ids, int bookmarkMs) async {
    final list = [for (final id in ids) if (id > 0) id];
    if (list.isEmpty) return 0;
    final ms = bookmarkMs < 0 ? 0 : bookmarkMs;
    return (db.update(db.tracks)..where((t) => t.id.isIn(list)))
        .write(TracksCompanion(bookmarkMs: Value(ms)));
  }

  /// 真正从曲库删除一批曲目：同步清理我的歌单关联、最近播放与队列快照。
  /// 删除后剩余我的歌单条目会按 0..n-1 重新编号，保持顺序连续。
  Future<int> deleteTracks(Iterable<int> ids) async {
    final list = {for (final id in ids) if (id > 0) id}.toList();
    if (list.isEmpty) return 0;
    return db.transaction(() async {
      final affectedPlaylists = await (db.select(db.playlistTracks)
            ..where((t) => t.trackId.isIn(list)))
          .get();
      await (db.delete(db.playlistTracks)..where((t) => t.trackId.isIn(list))).go();
      await (db.delete(db.recentPlays)..where((r) => r.trackId.isIn(list))).go();
      final deleted = await (db.delete(db.tracks)..where((t) => t.id.isIn(list))).go();
      // 重新编号受影响的我的歌单。
      final playlistIds = {for (final r in affectedPlaylists) r.playlistId};
      for (final pid in playlistIds) {
        final rows = await (db.select(db.playlistTracks)
              ..where((t) => t.playlistId.equals(pid))
              ..orderBy([
                (t) => OrderingTerm.asc(t.position),
                (t) => OrderingTerm.asc(t.trackId),
              ]))
            .get();
        for (var i = 0; i < rows.length; i++) {
          if (rows[i].position == i) continue;
          await (db.update(db.playlistTracks)
                ..where((t) => t.playlistId.equals(pid) & t.trackId.equals(rows[i].trackId)))
              .write(PlaylistTracksCompanion(position: Value(i)));
        }
      }
      // 清理队列快照中已删除的曲目，避免下次启动恢复出已被删除/失效的项。
      final snapshot = await (db.select(db.playerStates)..where((p) => p.id.equals(1))).getSingleOrNull();
      if (snapshot != null) {
        final idsInQueue = decodeQueueIds(snapshot.queueIds);
        final currentId = snapshot.currentIndex >= 0 && snapshot.currentIndex < idsInQueue.length
            ? idsInQueue[snapshot.currentIndex]
            : null;
        final remaining = [for (final id in idsInQueue) if (!list.contains(id)) id];
        if (remaining.isEmpty) {
          await (db.delete(db.playerStates)..where((p) => p.id.equals(1))).go();
        } else {
          var newIndex = currentId == null ? -1 : remaining.indexOf(currentId);
          if (newIndex < 0) newIndex = snapshot.currentIndex.clamp(0, remaining.length - 1);
          await (db.update(db.playerStates)..where((p) => p.id.equals(1))).write(
            PlayerStatesCompanion(
              queueIds: Value(remaining.join(',')),
              currentIndex: Value(newIndex),
              updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
            ),
          );
        }
      }
      return deleted;
    });
  }

  /// 我的歌单概要（新建的在前）。
  Future<List<Playlist>> playlists() async =>
      (db.select(db.playlists)..orderBy([(p) => OrderingTerm.desc(p.createdAt)])).get();

  Future<Playlist?> playlistById(int playlistId) async =>
      (db.select(db.playlists)..where((p) => p.id.equals(playlistId))).getSingleOrNull();

  Future<int> createPlaylist(String name) {
    return db.into(db.playlists).insert(
          PlaylistsCompanion.insert(
            name: name.trim(),
            createdAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
  }

  /// 重命名我的歌单；不存在时返回 false。
  Future<bool> renamePlaylist(int playlistId, String name) async {
    final updated = await (db.update(db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(name: Value(name.trim())));
    return updated > 0;
  }

  /// 删除我的歌单及其关联曲目。
  Future<void> deletePlaylist(int playlistId) async {
    await db.transaction(() async {
      await (db.delete(db.playlistTracks)..where((t) => t.playlistId.equals(playlistId))).go();
      await (db.delete(db.playlists)..where((p) => p.id.equals(playlistId))).go();
    });
  }

  /// 向我的歌单追加曲目（去重）。曲目已在列表内时保持原位置不变，返回 false。
  /// 追加位置取当前最大 position + 1，保证移除后的空位不会被复用。
  Future<bool> addToPlaylist(int playlistId, int trackId) async {
    return db.transaction(() async {
      final existing = await (db.select(db.playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId) & t.trackId.equals(trackId)))
          .getSingleOrNull();
      if (existing != null) return false;
      final rows = await (db.select(db.playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.desc(t.position)]))
          .get();
      final nextPosition = rows.isEmpty ? 0 : rows.first.position + 1;
      await db.into(db.playlistTracks).insert(
            PlaylistTracksCompanion.insert(
              playlistId: playlistId,
              trackId: trackId,
              position: Value(nextPosition),
            ),
          );
      return true;
    });
  }

  /// 批量加入我的歌单，返回新增数量（已存在的跳过）。
  Future<int> addTracksToPlaylist(int playlistId, Iterable<int> trackIds) async {
    var added = 0;
    for (final id in trackIds) {
      if (await addToPlaylist(playlistId, id)) added++;
    }
    return added;
  }

  /// 从我的歌单移除曲目，并把剩余条目按 0..n-1 重新编号，position 始终连续有序。
  Future<void> removeFromPlaylist(int playlistId, int trackId) async {
    await db.transaction(() async {
      await (db.delete(db.playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId) & t.trackId.equals(trackId)))
          .go();
      final rows = await (db.select(db.playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position), (t) => OrderingTerm.asc(t.trackId)]))
          .get();
      for (var i = 0; i < rows.length; i++) {
        if (rows[i].position == i) continue;
        await (db.update(db.playlistTracks)
              ..where((t) => t.playlistId.equals(playlistId) & t.trackId.equals(rows[i].trackId)))
            .write(PlaylistTracksCompanion(position: Value(i)));
      }
    });
  }

  /// 我的歌单内曲目，按 position 升序。返回的曲目带真实 id（播放记录需要）。
  Future<List<Track>> playlistTracks(int playlistId) async {
    final rows = await (db.select(db.playlistTracks)
          ..where((t) => t.playlistId.equals(playlistId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.position),
            (t) => OrderingTerm.asc(t.trackId),
          ]))
        .get();
    final ids = [for (final r in rows) r.trackId];
    if (ids.isEmpty) return const [];
    final rowsTracks = await (db.select(db.tracks)..where((t) => t.id.isIn(ids))).get();
    final byId = {for (final t in rowsTracks) t.id: _toTrack(t)};
    return [for (final id in ids) ?byId[id]];
  }

  /// 各我的歌单的曲目数，便于概要列表一次查询。
  Future<Map<int, int>> playlistTrackCounts() async {
    final rows = await db.select(db.playlistTracks).get();
    final counts = <int, int>{};
    for (final r in rows) {
      counts[r.playlistId] = (counts[r.playlistId] ?? 0) + 1;
    }
    return counts;
  }

  /// 每首曲目已加入的我的歌单名称（按我的歌单列表顺序：新建的在前）。
  /// 供“添加到我的歌单”抽屉在歌曲行内提示该曲目已在哪些歌单中。
  Future<Map<int, List<String>>> playlistNamesByTrack() async {
    final playlists = await this.playlists();
    if (playlists.isEmpty) return const {};
    final orderById = {
      for (var i = 0; i < playlists.length; i++) playlists[i].id: i,
    };
    final nameById = {for (final p in playlists) p.id: p.name};
    final rows = await db.select(db.playlistTracks).get();
    final grouped = <int, List<({int order, String name})>>{};
    for (final r in rows) {
      final name = nameById[r.playlistId];
      final order = orderById[r.playlistId];
      if (name == null || order == null) continue;
      grouped.putIfAbsent(r.trackId, () => []).add((order: order, name: name));
    }
    return {
      for (final entry in grouped.entries)
        entry.key: ([...entry.value]..sort((a, b) => a.order.compareTo(b.order)))
            .map((x) => x.name)
            .toList(growable: false),
    };
  }

  // ------------------------------------------------------------ 播放队列快照

  /// 读取已保存的播放队列快照；首次启动或尚未播放过时返回 null。
  Future<PlayerState?> loadPlayerState() async {
    return (db.select(db.playerStates)..where((p) => p.id.equals(1))).getSingleOrNull();
  }

  /// 持久化播放队列快照（单行 upsert）。[queueIds] 为曲目 id 顺序，按字符串保存（含空队列）。
  Future<void> savePlayerState({
    required List<int> queueIds,
    required int currentIndex,
    required int positionMs,
    required bool shuffle,
    required String loopMode,
  }) async {
    await db.into(db.playerStates).insertOnConflictUpdate(
          PlayerStatesCompanion.insert(
            id: const Value(1),
            queueIds: Value(queueIds.join(',')),
            currentIndex: Value(currentIndex),
            positionMs: Value(positionMs < 0 ? 0 : positionMs),
            shuffle: Value(shuffle),
            loopMode: Value(loopMode),
            updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
  }

  /// 解析队列快照里的 id 列表（空串 / 非法 token 跳过，去重保序）。
  static List<int> decodeQueueIds(String raw) {
    final out = <int>[];
    final seen = <int>{};
    for (final part in raw.split(',')) {
      final id = int.tryParse(part.trim());
      if (id == null || id <= 0) continue;
      if (seen.add(id)) out.add(id);
    }
    return out;
  }

  /// 删除快照（例如队列全部曲目已不在曲库时）。
  Future<void> clearPlayerState() async {
    await db.delete(db.playerStates).go();
  }

  // ------------------------------------------------------------ 键值设置

  Future<String?> getSetting(String key) async {
    final row = await (db.select(db.appSettings)..where((s) => s.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) async {
    await db.into(db.appSettings).insertOnConflictUpdate(
          AppSettingsCompanion.insert(key: key, value: value),
        );
  }

  Future<void> removeSetting(String key) async {
    await (db.delete(db.appSettings)..where((s) => s.key.equals(key))).go();
  }

  // ------------------------------------------------------------ 已授权 SAF 目录

  /// 记录一个已获持久读权限的 SAF 目录（重复选同一目录时更新 addedAt）。
  Future<void> addSafFolder(String uri, {String displayName = ''}) async {
    if (uri.trim().isEmpty) return;
    await db.into(db.safFolders).insertOnConflictUpdate(
          SafFoldersCompanion.insert(
            uri: uri.trim(),
            displayName: Value(displayName),
            addedAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
  }

  Future<List<SafFolder>> safFolders() async =>
      (db.select(db.safFolders)..orderBy([(f) => OrderingTerm.asc(f.addedAt)])).get();

  Future<void> removeSafFolder(String uri) async {
    await (db.delete(db.safFolders)..where((f) => f.uri.equals(uri))).go();
  }

  Track _toTrack(rowdb.Track row) => Track(
        id: row.id,
        title: row.title,
        artist: row.artist,
        album: row.album,
        albumId: row.albumId,
        durationMs: row.durationMs,
        path: row.path,
        artworkKey: row.artworkKey,
        trackNumber: row.trackNumber,
        trackTotal: row.trackTotal,
        albumArtist: row.albumArtist,
        genre: row.genre,
        year: row.year,
        discNumber: row.discNumber,
        composer: row.composer,
        bitrate: row.bitrate,
        sampleRate: row.sampleRate,
        lyrics: row.lyrics,
        comment: row.comment,
        liked: row.liked,
        rating: row.rating,
        bookmarkMs: row.bookmarkMs,
      );
}
