import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/state/batch_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/search_provider.dart';

import 'support/fake_player_service.dart';

Track _track(
  int i, {
  required String title,
  required String artist,
  required String album,
  required String path,
  int? albumId,
  int durationMs = 60000,
}) =>
    Track(
      id: 0,
      title: title,
      artist: artist,
      album: album,
      albumId: albumId ?? i,
      durationMs: durationMs,
      path: path,
      artworkKey: '',
      trackNumber: i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('曲库搜索与格式筛选（纯逻辑）', () {
    final tracks = [
      _track(1, title: '夜曲', artist: '周杰伦', album: '十一月的萧邦', path: '/music/alpha.mp3'),
      _track(2, title: '稻香', artist: '周杰伦', album: '魔杰座', path: '/music/beta.FLAC'),
      _track(3, title: 'Hello', artist: 'Adele', album: '25', path: '/music/gamma.m4a'),
    ];

    test('空筛选条件返回原列表', () {
      final out = applyLibraryFilter(tracks, const LibraryFilter());
      expect(identical(out, tracks), isTrue);
      expect(const LibraryFilter().isActive, isFalse);
    });

    test('关键字匹配标题 / 歌手 / 专辑 / 文件名（不区分大小写，忽略首尾空格）', () {
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: 'hello')).map((t) => t.title), ['Hello']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: 'GAMMA')).map((t) => t.title), ['Hello']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: '  周杰伦 ')).map((t) => t.title), ['夜曲', '稻香']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: '魔杰座')).map((t) => t.title), ['稻香']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: '不存在的词')), isEmpty);
    });

    test('按扩展名筛选与组合筛选', () {
      expect(applyLibraryFilter(tracks, const LibraryFilter(extension: 'FLAC')).map((t) => t.title), ['稻香']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(extension: 'mp3')).map((t) => t.title), ['夜曲']);
      expect(
        applyLibraryFilter(tracks, const LibraryFilter(query: '周杰伦', extension: 'flac')).map((t) => t.title),
        ['稻香'],
      );
      expect(
        applyLibraryFilter(tracks, const LibraryFilter(query: '周杰伦', extension: 'm4a')),
        isEmpty,
      );
      expect(const LibraryFilter(query: 'x').isActive, isTrue);
      expect(const LibraryFilter(extension: 'mp3').isActive, isTrue);
    });

    test('availableExtensions 按固定顺序去重并追加未知格式', () {
      final list = [
        _track(1, title: 'a', artist: 'x', album: 'y', path: '/m/1.FLAC'),
        _track(2, title: 'b', artist: 'x', album: 'y', path: '/m/2.mp3'),
        _track(3, title: 'c', artist: 'x', album: 'y', path: '/m/3.m4a'),
        _track(4, title: 'd', artist: 'x', album: 'y', path: '/m/4.MP3'),
        _track(5, title: 'e', artist: 'x', album: 'y', path: '/m/5.xyz'),
        _track(6, title: 'f', artist: 'x', album: 'y', path: '/m/6.aiff'),
        _track(7, title: 'g', artist: 'x', album: 'y', path: '/m/noext'),
      ];
      expect(availableExtensions(list), ['mp3', 'flac', 'm4a', 'aiff', 'xyz']);
      expect(availableExtensions(const []), isEmpty);
    });

    test('LibraryFilter.copyWith 只覆盖指定字段', () {
      const f = LibraryFilter(query: 'a', extension: 'mp3');
      final g = f.copyWith(query: 'b');
      expect(g.query, 'b');
      expect(g.extension, 'mp3');
      final h = f.copyWith(extension: '');
      expect(h.query, 'a');
      expect(h.isActive, isTrue);
    });
  });

  group('曲库筛选 provider 与搜索历史', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late FakePlayerService fake;
    late ProviderContainer container;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      fake = FakePlayerService();
      await LibraryScanner(repo).mergeTracks([
        _track(1, title: '夜曲', artist: '周杰伦', album: '十一月的萧邦', path: '/music/alpha.mp3'),
        _track(2, title: '稻香', artist: '周杰伦', album: '魔杰座', path: '/music/beta.FLAC'),
        _track(3, title: 'Hello', artist: 'Adele', album: '25', path: '/music/gamma.m4a'),
      ]);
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

    test('filteredLibraryProvider / libraryExtensionsProvider 随筛选条件更新', () async {
      await container.read(libraryProvider.future);
      expect(container.read(filteredLibraryProvider), hasLength(3));
      expect(container.read(libraryExtensionsProvider), ['mp3', 'flac', 'm4a']);

      final notifier = container.read(libraryFilterProvider.notifier);
      notifier.setQuery('周杰伦');
      expect(container.read(filteredLibraryProvider).map((t) => t.title), ['夜曲', '稻香']);
      expect(container.read(libraryFilterProvider).isActive, isTrue);

      notifier.setExtension('flac');
      expect(container.read(filteredLibraryProvider).map((t) => t.title), ['稻香']);

      notifier.setQuery('hello');
      expect(container.read(filteredLibraryProvider), isEmpty);

      notifier.clear();
      expect(container.read(libraryFilterProvider).query, '');
      expect(container.read(libraryFilterProvider).extension, '');
      expect(container.read(filteredLibraryProvider), hasLength(3));
    });

    test('LibrarySearch.search 复用同一套筛选规则', () async {
      final search = LibrarySearch(repo);
      expect((await search.search('周杰伦')).map((t) => t.title), ['夜曲', '稻香']);
      expect((await search.search('', extension: 'm4a')).map((t) => t.title), ['Hello']);
      expect(await search.search('周杰伦', extension: 'm4a'), isEmpty);
    });

    test('搜索历史：去重、置顶、最多 8 条、删除、清空并持久化', () async {
      final history = container.read(searchHistoryProvider.notifier);
      container.read(searchHistoryProvider);
      expect(container.read(searchHistoryProvider), isEmpty);

      await history.add('  夜曲  ');
      await history.add('');
      await history.add('   ');
      await history.add('稻香');
      await history.add('夜曲');
      expect(container.read(searchHistoryProvider), ['夜曲', '稻香']);

      final saved = await repo.getSetting(kSettingSearchHistory);
      expect(jsonDecode(saved!), ['夜曲', '稻香']);

      for (var i = 0; i < 10; i++) {
        await history.add('term$i');
      }
      final list = container.read(searchHistoryProvider);
      expect(list, hasLength(kMaxSearchHistory));
      expect(list.first, 'term9');
      expect(list, isNot(contains('夜曲')));
      expect(jsonDecode((await repo.getSetting(kSettingSearchHistory))!), hasLength(kMaxSearchHistory));

      await history.remove('term9');
      expect(container.read(searchHistoryProvider), isNot(contains('term9')));
      expect(jsonDecode((await repo.getSetting(kSettingSearchHistory))!), isNot(contains('term9')));

      await history.clear();
      expect(container.read(searchHistoryProvider), isEmpty);
      expect(await repo.getSetting(kSettingSearchHistory), '[]');
    });

    test('搜索历史在新会话中从数据库恢复', () async {
      final history = container.read(searchHistoryProvider.notifier);
      container.read(searchHistoryProvider);
      await history.add('夜曲');
      await history.add('稻香');

      final fresh = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
        ],
      );
      addTearDown(fresh.dispose);
      fresh.read(searchHistoryProvider);
      // build() 通过 microtask 异步读取数据库。
      for (var i = 0; i < 40 && fresh.read(searchHistoryProvider).isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(fresh.read(searchHistoryProvider), ['稻香', '夜曲']);
    });
  });

  group('多选状态与批量操作编码', () {
    test('SelectionNotifier toggle / selectAll / clear', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sel = container.read(selectionProvider.notifier);
      expect(sel.active, isFalse);

      sel.toggle(5);
      expect(container.read(selectionProvider), {5});
      expect(sel.active, isTrue);

      sel.toggle(6);
      expect(container.read(selectionProvider), {5, 6});
      sel.toggle(5);
      expect(container.read(selectionProvider), {6});
      sel.toggle(6);
      expect(container.read(selectionProvider), isEmpty);

      sel.selectAll(const [
        Track(
          id: 1,
          title: 'a',
          artist: 'x',
          album: 'y',
          albumId: 1,
          durationMs: 1,
          path: '/m/a.mp3',
          artworkKey: '',
        ),
        Track(
          id: 2,
          title: 'b',
          artist: 'x',
          album: 'y',
          albumId: 1,
          durationMs: 1,
          path: '/m/b.mp3',
          artworkKey: '',
        ),
        Track(
          id: 0,
          title: 'c',
          artist: 'x',
          album: 'y',
          albumId: 1,
          durationMs: 1,
          path: '/m/c.mp3',
          artworkKey: '',
        ),
      ]);
      expect(container.read(selectionProvider), {1, 2});
      sel.clear();
      expect(container.read(selectionProvider), isEmpty);
      expect(sel.active, isFalse);
    });

    test('encodeIdList 与 BatchAction 标签', () {
      expect(encodeIdList([1, 2, 3]), '[1,2,3]');
      expect(encodeIdList(const []), '[]');
      expect(BatchAction.values.map((a) => a.label), ['加入我的歌单', '加入队列', '下一首播放']);
    });
  });
}
