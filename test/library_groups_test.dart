import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';

import 'support/fake_player_service.dart';

Track _track(
  int i, {
  String? title,
  String? artist,
  String? album,
  int? albumId,
  String? path,
  String artworkKey = '',
  int? trackNumber,
  int durationMs = 60000,
}) =>
    Track(
      id: 0,
      title: title ?? 'Song $i',
      artist: artist ?? 'Artist $i',
      album: album ?? 'Album $i',
      albumId: albumId ?? i,
      durationMs: durationMs,
      path: path ?? '/music/song_$i.mp3',
      artworkKey: artworkKey,
      trackNumber: trackNumber ?? i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repo;
  late LibraryScanner scanner;
  late FakePlayerService fake;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(openInMemoryDatabase());
    repo = LibraryRepository(db);
    scanner = LibraryScanner(repo);
    fake = FakePlayerService();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        playerServiceProvider.overrideWithValue(fake),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  group('专辑 / 歌手分组', () {
    test('albumGroupsProvider 按专辑聚合、统计并排序', () async {
      await scanner.mergeTracks([
        _track(1, title: 'Alpha-2', artist: 'A', album: 'Alpha', albumId: 10, trackNumber: 2, durationMs: 1000),
        _track(2, title: 'Alpha-1', artist: 'C', album: 'Alpha', albumId: 10, trackNumber: 1, durationMs: 500),
        _track(3, title: 'Beta-2', artist: 'B', album: 'Beta', albumId: 20, trackNumber: 2, durationMs: 3000),
        _track(
          4,
          title: 'Beta-1',
          artist: 'B',
          album: 'Beta',
          albumId: 20,
          trackNumber: 1,
          durationMs: 2000,
          artworkKey: 'content://art/20',
        ),
        _track(5, title: 'Gamma-1', artist: 'A', album: 'Gamma', albumId: 30, trackNumber: 1, durationMs: 700),
      ]);
      await container.read(libraryProvider.future);

      final groups = container.read(albumGroupsProvider);
      expect(groups.map((g) => g.name), ['Alpha', 'Beta', 'Gamma']);

      final alpha = groups[0];
      expect(alpha.id, 10);
      expect(alpha.artist, '多位艺人');
      expect(alpha.trackCount, 2);
      expect(alpha.durationMs, 1500);
      expect(alpha.artworkKey, '');
      expect(alpha.tracks.map((t) => t.title), ['Alpha-1', 'Alpha-2']);

      final beta = groups[1];
      expect(beta.id, 20);
      expect(beta.artist, 'B');
      expect(beta.trackCount, 2);
      expect(beta.durationMs, 5000);
      expect(beta.artworkKey, 'content://art/20');
      expect(beta.tracks.map((t) => t.title), ['Beta-1', 'Beta-2']);

      final gamma = groups[2];
      expect(gamma.artist, 'A');
      expect(gamma.durationMs, 700);

      // 旧接口 albumsProvider 仍可用（图标网格的轻量投影）。
      final albums = container.read(albumsProvider);
      expect(albums.map((a) => a.name), ['Alpha', 'Beta', 'Gamma']);
    });

    test('artistGroupsProvider 按歌手聚合（曲目数 / 专辑数 / 排序）', () async {
      await scanner.mergeTracks([
        _track(1, title: 'Zed-B', artist: 'Zed', album: 'Beta', albumId: 2, trackNumber: 2),
        _track(2, title: 'Zed-A', artist: 'Zed', album: 'Alpha', albumId: 1, trackNumber: 1),
        _track(3, title: 'Amy-2', artist: 'Amy', album: 'One', albumId: 3, trackNumber: 2),
        _track(4, title: 'Amy-1', artist: 'Amy', album: 'One', albumId: 3, trackNumber: 1),
      ]);
      await container.read(libraryProvider.future);

      final groups = container.read(artistGroupsProvider);
      expect(groups.map((g) => g.name), ['Amy', 'Zed']);

      final amy = groups[0];
      expect(amy.trackCount, 2);
      expect(amy.albumCount, 1);
      expect(amy.tracks.map((t) => t.title), ['Amy-1', 'Amy-2']);

      final zed = groups[1];
      expect(zed.trackCount, 2);
      expect(zed.albumCount, 2);
      expect(zed.tracks.map((t) => t.title), ['Zed-A', 'Zed-B']);

      // 仓库按歌手查询与分组顺序一致。
      final byArtist = await repo.tracksByArtist('Zed');
      expect(byArtist.map((t) => t.title), ['Zed-A', 'Zed-B']);
    });
  });

  group('曲库分页懒加载', () {
    test('第一页 50 首，loadMore 按页追加到全部并保持边界', () async {
      await scanner.mergeTracks([
        for (var i = 0; i < 120; i++)
          _track(
            i,
            title: 'P${i.toString().padLeft(3, '0')}',
            path: '/music/p_$i.mp3',
            albumId: 1,
            album: 'Big',
            trackNumber: i,
          ),
      ]);
      await container.read(libraryProvider.future);

      expect(kLibraryPageSize, 50);
      var page = container.read(libraryPagingProvider);
      expect(page.initialized, isTrue);
      expect(page.total, 120);
      expect(page.tracks, hasLength(50));
      expect(page.hasMore, isTrue);

      container.read(libraryPagingProvider.notifier).loadMore();
      page = container.read(libraryPagingProvider);
      expect(page.tracks, hasLength(100));
      expect(page.hasMore, isTrue);

      container.read(libraryPagingProvider.notifier).loadMore();
      page = container.read(libraryPagingProvider);
      expect(page.tracks, hasLength(120));
      expect(page.hasMore, isFalse);

      // 已全部加载后再次 loadMore 不再变化。
      container.read(libraryPagingProvider.notifier).loadMore();
      expect(container.read(libraryPagingProvider).tracks, hasLength(120));
    });

    test('曲库为空 / 未加载时状态边界正确', () async {
      expect(container.read(libraryPagingProvider).initialized, isFalse);

      await container.read(libraryProvider.future);
      final empty = container.read(libraryPagingProvider);
      expect(empty.initialized, isTrue);
      expect(empty.total, 0);
      expect(empty.tracks, isEmpty);
      expect(empty.hasMore, isFalse);
      container.read(libraryPagingProvider.notifier).loadMore();
      expect(container.read(libraryPagingProvider).tracks, isEmpty);
    });

    test('仓库 tracksPage 与全量排序一致', () async {
      await scanner.mergeTracks([
        for (var i = 0; i < 60; i++)
          _track(
            i,
            title: 'T${i.toString().padLeft(2, '0')}',
            path: '/music/t_$i.mp3',
            albumId: 1,
            album: 'Same',
            trackNumber: i,
          ),
      ]);
      final all = await repo.allTracks();
      final first = await repo.tracksPage(limit: 50);
      final rest = await repo.tracksPage(limit: 50, offset: 50);
      expect(first, hasLength(50));
      expect(rest, hasLength(10));
      expect([...first, ...rest].map((t) => t.id), all.map((t) => t.id));
    });
  });
}
