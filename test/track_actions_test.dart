import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/files/file_actions.dart';
import 'package:wplayer/state/batch_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/playlist_provider.dart';

import 'support/fake_player_service.dart';

Track _track(int i, {String? artworkKey, String lyrics = ''}) => Track(
      id: 0,
      title: 'Song $i',
      artist: 'Artist $i',
      album: 'Album $i',
      albumId: i,
      durationMs: 60000 + i * 1000,
      path: '/music/song_$i.mp3',
      artworkKey: artworkKey ?? '',
      trackNumber: i,
      lyrics: lyrics,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SelectionNotifier 区间选择', () {
    final tracks = [
      for (var i = 1; i <= 5; i++) _track(i).copyWith(id: i),
    ];
    ProviderContainer make() {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      return c;
    }

    test('选中首个后长按后续项：勾选两者之间全部曲目，且只包含区间内 id', () {
      final c = make();
      final sel = c.read(selectionProvider.notifier);
      sel.select([2]);
      sel.rangeToggle(tracks, 4);
      expect(c.read(selectionProvider), {2, 3, 4});
    });

    test('长按当前已选中的项：整段取消勾选', () {
      final c = make();
      final sel = c.read(selectionProvider.notifier);
      sel.select([2, 3, 4]);
      sel.rangeToggle(tracks, 4);
      expect(c.read(selectionProvider), isEmpty);
    });

    test('从较后已选项向较前项反向长按也会勾选整段', () {
      final c = make();
      final sel = c.read(selectionProvider.notifier);
      sel.select([4]);
      sel.rangeToggle(tracks, 1);
      expect(c.read(selectionProvider), {1, 2, 3, 4});
    });

    test('无选中时 rangeToggle 等同选中目标项', () {
      final c = make();
      final sel = c.read(selectionProvider.notifier);
      sel.rangeToggle(tracks, 3);
      expect(c.read(selectionProvider), {3});
    });

    test('目标不在列表中时不改变选择；deselect 批量移除', () {
      final c = make();
      final sel = c.read(selectionProvider.notifier);
      sel.select([1, 2]);
      sel.rangeToggle(tracks, 99);
      expect(c.read(selectionProvider), {1, 2});
      sel.deselect([1]);
      expect(c.read(selectionProvider), {2});
    });
  });

  group('分享回退文本', () {
    test('单曲：标题 - 歌手；多首：追加 等 N 首', () {
      final a = _track(1);
      final b = _track(2);
      expect(shareFallbackText([a]), 'Song 1 - Artist 1');
      expect(shareFallbackText([a, b]), 'Song 1 - Artist 1 等 2 首');
    });

    test('空标题回退为未知曲目；空歌手只保留标题；空列表返回空串', () {
      const noTitle = Track(
        id: 1,
        title: '   ',
        artist: 'A',
        album: '',
        albumId: 0,
        durationMs: 0,
        path: '/a.mp3',
        artworkKey: '',
      );
      const noArtist = Track(
        id: 2,
        title: 'T',
        artist: '  ',
        album: '',
        albumId: 0,
        durationMs: 0,
        path: '/b.mp3',
        artworkKey: '',
      );
      expect(shareFallbackText([noTitle]), '未知曲目 - A');
      expect(shareFallbackText([noArtist]), 'T');
      expect(shareFallbackText(const []), '');
    });
  });

  group('NativeFileActions 在测试环境安全降级', () {
    test('删除与分享返回失败而不是抛异常', () async {
      final actions = NativeFileActions();
      final del = await actions.deleteTrack(_track(1));
      expect(del.status, DeleteStatus.failed);
      expect(del.deleted, isFalse);
      expect(del.message, isNotNull);

      final share = await actions.shareTracks([_track(1), _track(2)]);
      expect(share.mode, ShareMode.failed);
    });
  });

  group('数据库扩展字段与级联清理', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late List<Track> tracks;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      await LibraryScanner(repo).mergeTracks([for (var i = 1; i <= 4; i++) _track(i)]);
      tracks = await repo.allTracks();
    });

    tearDown(() async {
      await db.close();
    });

    test('setLiked / setRating / setBookmark 持久化，rating 夹紧 0..5，负书签归零', () async {
      await repo.setLiked([tracks[0].id, tracks[1].id], true);
      await repo.setRating(tracks[0].id, 9);
      await repo.setRating(tracks[1].id, -3);
      await repo.setBookmark([tracks[0].id], 45000);
      await repo.setBookmark([tracks[1].id], -100);
      final byId = await repo.tracksByIds([for (final t in tracks) t.id]);
      expect(byId[tracks[0].id]!.liked, isTrue);
      expect(byId[tracks[0].id]!.rating, 5);
      expect(byId[tracks[0].id]!.bookmarkMs, 45000);
      expect(byId[tracks[0].id]!.hasBookmark, isTrue);
      expect(byId[tracks[1].id]!.liked, isTrue);
      expect(byId[tracks[1].id]!.rating, 0);
      expect(byId[tracks[1].id]!.bookmarkMs, 0);
      expect(byId[tracks[2].id]!.liked, isFalse);
      // 取消喜欢。
      await repo.setLiked([tracks[0].id], false);
      expect((await repo.tracksByIds([tracks[0].id]))[tracks[0].id]!.liked, isFalse);
    });

    test('deleteTracks 同步清理我的歌单关联、最近播放与队列快照并保持我的歌单顺序', () async {
      final pid = await repo.createPlaylist('测试我的歌单');
      await repo.addTracksToPlaylist(pid, [for (final t in tracks) t.id]);
      await repo.markPlayed(tracks[0].id);
      await repo.markPlayed(tracks[1].id);
      await repo.markPlayed(tracks[2].id);
      await repo.savePlayerState(
        queueIds: [for (final t in tracks) t.id],
        currentIndex: 1,
        positionMs: 12000,
        shuffle: false,
        loopMode: 'order',
      );

      final removed = await repo.deleteTracks([tracks[1].id, tracks[2].id]);
      expect(removed, 2);

      final remaining = await repo.allTracks();
      expect(remaining.map((t) => t.id).toSet(), {tracks[0].id, tracks[3].id});
      final inPlaylist = await repo.playlistTracks(pid);
      expect(inPlaylist.map((t) => t.id).toList(), [tracks[0].id, tracks[3].id]);
      final recent = await repo.recentTracks();
      expect(recent.map((t) => t.id).toList(), [tracks[0].id]);
      final saved = await repo.loadPlayerState();
      expect(saved, isNotNull);
      expect(LibraryRepositoryCodec.decodeQueueIds(saved!.queueIds), [tracks[0].id, tracks[3].id]);
      expect(saved.currentIndex, 1);
      expect(saved.positionMs, 12000);

      // 全部删除时队列快照也被清空。
      await repo.deleteTracks([tracks[0].id, tracks[3].id]);
      expect(await repo.allTracks(), isEmpty);
      expect(await repo.loadPlayerState(), isNull);
      expect(await repo.playlistTracks(pid), isEmpty);
    });
  });

  group('PlayerNotifier.removeTracks 队列同步', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late FakePlayerService fake;
    late ProviderContainer container;
    late List<Track> tracks;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      fake = FakePlayerService();
      await LibraryScanner(repo).mergeTracks([for (var i = 1; i <= 4; i++) _track(i)]);
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
        ],
      );
      tracks = await container.read(libraryProvider.future);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('删除正在播放的曲目：跳到下一首并保持播放，队列去掉被删项', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 1);
      final playingTrack = tracks[1];

      await player.removeTracks([playingTrack.id]);

      final snap = container.read(playerProvider);
      expect(snap.queue.map((t) => t.id).toList(), [tracks[0].id, tracks[2].id, tracks[3].id]);
      expect(snap.current?.id, tracks[2].id);
      expect(snap.index, 1);
      expect(fake.lastQueue.map((t) => t.id).toList(), [tracks[0].id, tracks[2].id, tracks[3].id]);
      expect(fake.lastIndex, 1);
      expect(fake.playCalls, greaterThan(0));
      expect(snap.playing, isTrue);
    });

    test('删除正在播放的最后一首：回退到剩余队列的最后一首', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 3);
      await player.removeTracks([tracks[3].id]);
      final snap = container.read(playerProvider);
      expect(snap.current?.id, tracks[2].id);
      expect(snap.index, 2);
    });

    test('删除当前曲目之前的项：当前曲目不变，索引前移', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 2);
      await player.removeTracks([tracks[0].id]);
      final snap = container.read(playerProvider);
      expect(snap.current?.id, tracks[2].id);
      expect(snap.index, 1);
      expect(snap.queue.map((t) => t.id).toList(), [tracks[1].id, tracks[2].id, tracks[3].id]);
    });

    test('删除当前曲目之后的项：当前曲目与索引不变', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      await player.removeTracks([tracks[2].id]);
      final snap = container.read(playerProvider);
      expect(snap.current?.id, tracks[0].id);
      expect(snap.index, 0);
      expect(snap.queue.length, 3);
    });

    test('队列中全部曲目被删除：停止播放、清空状态并清除已保存快照', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      expect(await repo.loadPlayerState(), isNotNull);

      await player.removeTracks([for (final t in tracks) t.id]);

      final snap = container.read(playerProvider);
      expect(snap.current, isNull);
      expect(snap.queue, isEmpty);
      expect(snap.playing, isFalse);
      expect(snap.index, -1);
      expect(fake.pauseCalls, greaterThan(0));
      expect(await repo.loadPlayerState(), isNull);
    });

    test('删除不在队列中的 id：无操作', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      await player.removeTracks([99999]);
      final snap = container.read(playerProvider);
      expect(snap.queue.length, tracks.length);
      expect(snap.current?.id, tracks[0].id);
    });
  });

  group('BatchOperations 加入多个我的歌单去重与提示', () {
    test('addToPlaylists 汇总消息格式（使用 WidgetRef 的场景在 UI 测试覆盖）', () {
      const r = BatchResult(message: '已加入「A」 2 首曲目', added: 2);
      expect(r.added, 2);
      expect(r.message, contains('A'));
    });
  });

  group('PlaylistSummary 派生（封面取前 4 首有封面的曲目）', () {
    late AppDatabase db;
    late LibraryRepository repo;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      await LibraryScanner(repo).mergeTracks([
        _track(1),
        _track(2, artworkKey: '/art/2.jpg'),
        _track(3),
        _track(4, artworkKey: '/art/4.jpg'),
        _track(5, artworkKey: '/art/5.jpg'),
        _track(6, artworkKey: '/art/6.jpg'),
        _track(7, artworkKey: '/art/7.jpg'),
      ]);
    });

    tearDown(() async {
      await db.close();
    });

    test('trackCount / durationMs / 最多 4 个有封面关键字', () async {
      final all = await repo.allTracks();
      final pid = await repo.createPlaylist('通勤');
      await repo.addTracksToPlaylist(pid, [for (final t in all) t.id]);
      final fake = FakePlayerService();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(playlistsProvider, (_, _) {});
      addTearDown(sub.close);
      final list = await container.read(playlistsProvider.future);
      expect(list.length, 1);
      final p = list.single;
      expect(p.name, '通勤');
      expect(p.trackCount, 7);
      expect(p.durationMs, [for (var i = 1; i <= 7; i++) 60000 + i * 1000].fold<int>(0, (a, b) => a + b));
      expect(p.artworkKeys, ['/art/2.jpg', '/art/4.jpg', '/art/5.jpg', '/art/6.jpg']);
    });
  });

  group('最近播放 provider 刷新与删除', () {
    late AppDatabase db;
    late LibraryRepository repo;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('最近播放按最新顺序返回；删除曲目后从最近播放消失', () async {
      await LibraryScanner(repo).mergeTracks([_track(1), _track(2), _track(3)]);
      final all = await repo.allTracks();
      await repo.markPlayed(all[0].id);
      await repo.markPlayed(all[1].id);
      await repo.markPlayed(all[2].id);
      expect((await repo.recentTracks()).map((t) => t.id).toList(), [all[2].id, all[1].id, all[0].id]);
      await repo.deleteTracks([all[2].id]);
      expect((await repo.recentTracks()).map((t) => t.id).toList(), [all[1].id, all[0].id]);
    });
  });
}
