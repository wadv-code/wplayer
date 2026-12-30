import 'package:drift/drift.dart';

part 'app_database.g.dart';

/// 曲目表：曲库索引，按 albumId/artist/path 建索引。
class Tracks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().withDefault(const Constant('未知曲目'))();
  TextColumn get artist => text().withDefault(const Constant('未知艺术家'))();
  TextColumn get album => text().withDefault(const Constant('未知专辑'))();
  IntColumn get albumId => integer().withDefault(const Constant(0))();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  TextColumn get path => text().unique()();
  IntColumn get trackNumber => integer().withDefault(const Constant(0))();
  IntColumn get trackTotal => integer().withDefault(const Constant(0))();
  TextColumn get artworkKey => text().withDefault(const Constant(''))();
  IntColumn get lastScannedAt => integer().withDefault(const Constant(0))();

  // ---- 完整标签元信息（v3 新增，全部带默认值，旧数据迁移后为空/0） ----
  TextColumn get albumArtist => text().withDefault(const Constant(''))();
  TextColumn get genre => text().withDefault(const Constant(''))();
  IntColumn get year => integer().withDefault(const Constant(0))();
  IntColumn get discNumber => integer().withDefault(const Constant(0))();
  TextColumn get composer => text().withDefault(const Constant(''))();

  /// 比特率（bps）。
  IntColumn get bitrate => integer().withDefault(const Constant(0))();

  /// 采样率（Hz）。
  IntColumn get sampleRate => integer().withDefault(const Constant(0))();
  TextColumn get lyrics => text().withDefault(const Constant(''))();
  TextColumn get comment => text().withDefault(const Constant(''))();

  // ---- 扩展曲目状态（v4 新增，带默认值，旧数据迁移后为未喜欢/未评分/无书签） ----
  BoolColumn get liked => boolean().withDefault(const Constant(false))();
  IntColumn get rating => integer().withDefault(const Constant(0))();

  /// 书签保存的播放进度（毫秒；0 表示未设置）。
  IntColumn get bookmarkMs => integer().withDefault(const Constant(0))();
}

class Playlists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get createdAt => integer().withDefault(const Constant(0))();
}

class PlaylistTracks extends Table {
  IntColumn get playlistId => integer().references(Playlists, #id)();
  IntColumn get trackId => integer().references(Tracks, #id)();
  IntColumn get position => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {playlistId, trackId};
}

class RecentPlays extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get trackId => integer().references(Tracks, #id)();
  IntColumn get playedAt => integer()();
}

/// 播放队列快照：只保留一行（id = 1），保存队列曲目 id 顺序、当前索引、播放位置与播放模式。
class PlayerStates extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  TextColumn get queueIds => text().withDefault(const Constant(''))();
  IntColumn get currentIndex => integer().withDefault(const Constant(-1))();
  IntColumn get positionMs => integer().withDefault(const Constant(0))();
  BoolColumn get shuffle => boolean().withDefault(const Constant(false))();
  TextColumn get loopMode => text().withDefault(const Constant('off'))();
  IntColumn get updatedAt => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 应用设置（键值）。
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// 已授权的 SAF 目录（tree URI），刷新扫描时重新遍历。
class SafFolders extends Table {
  TextColumn get uri => text()();
  TextColumn get displayName => text().withDefault(const Constant(''))();
  IntColumn get addedAt => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {uri};
}

@DriftDatabase(tables: [
  Tracks,
  Playlists,
  PlaylistTracks,
  RecentPlays,
  PlayerStates,
  AppSettings,
  SafFolders,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await customStatement('CREATE INDEX IF NOT EXISTS idx_tracks_album ON tracks (album_id)');
          await customStatement('CREATE INDEX IF NOT EXISTS idx_tracks_artist ON tracks (artist)');
          await customStatement('CREATE INDEX IF NOT EXISTS idx_recent_played ON recent_plays (played_at)');
        },
        onUpgrade: (m, from, to) async {
          // v1 -> v2：新增播放队列快照 / 设置 / SAF 目录表，只建新表，不动曲库/我的歌单数据。
          if (from < 2) {
            await m.createTable(playerStates);
            await m.createTable(appSettings);
            await m.createTable(safFolders);
          }
          // v2 -> v3：曲目表补齐完整标签字段（专辑歌手/流派/年份/碟号/作曲/音质/歌词/备注），
          // 只加列不重建表，已有曲目 id、我的歌单、最近播放与队列引用保持不变。
          if (from < 3) {
            await m.addColumn(tracks, tracks.trackTotal);
            await m.addColumn(tracks, tracks.albumArtist);
            await m.addColumn(tracks, tracks.genre);
            await m.addColumn(tracks, tracks.year);
            await m.addColumn(tracks, tracks.discNumber);
            await m.addColumn(tracks, tracks.composer);
            await m.addColumn(tracks, tracks.bitrate);
            await m.addColumn(tracks, tracks.sampleRate);
            await m.addColumn(tracks, tracks.lyrics);
            await m.addColumn(tracks, tracks.comment);
          }
          // v3 -> v4：曲目表新增喜欢 / 星级评分 / 书签进度字段，只加列不动旧数据。
          if (from < 4) {
            await m.addColumn(tracks, tracks.liked);
            await m.addColumn(tracks, tracks.rating);
            await m.addColumn(tracks, tracks.bookmarkMs);
          }
        },
      );
}
