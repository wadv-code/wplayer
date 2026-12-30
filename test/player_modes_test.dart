import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/play_mode.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';

import 'support/fake_player_service.dart';

Track _track(int i) => Track(
      id: 0,
      title: 'Song $i',
      artist: 'Artist $i',
      album: 'Album $i',
      albumId: i,
      durationMs: 120000,
      path: '/music/song_$i.mp3',
      artworkKey: '',
      trackNumber: i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlayMode 枚举映射', () {
    test('顺序循环：顺序 -> 列表循环 -> 单曲循环 -> 随机 -> 顺序', () {
      expect(PlayMode.values.map((m) => m.label).toList(), ['顺序播放', '列表循环', '单曲循环', '随机播放']);
      var mode = PlayMode.order;
      final visited = <PlayMode>[mode];
      for (var i = 0; i < 4; i++) {
        mode = mode.next;
        visited.add(mode);
      }
      expect(visited, [
        PlayMode.order,
        PlayMode.loopAll,
        PlayMode.loopOne,
        PlayMode.shuffle,
        PlayMode.order,
      ]);
    });

    test('映射到 just_audio 的 loop / shuffle', () {
      expect(PlayMode.order.loop, LoopMode.off);
      expect(PlayMode.order.shuffleEnabled, isFalse);
      expect(PlayMode.loopAll.loop, LoopMode.all);
      expect(PlayMode.loopAll.shuffleEnabled, isFalse);
      expect(PlayMode.loopOne.loop, LoopMode.one);
      expect(PlayMode.loopOne.shuffleEnabled, isFalse);
      expect(PlayMode.shuffle.loop, LoopMode.all);
      expect(PlayMode.shuffle.shuffleEnabled, isTrue);
    });

    test('from / parse / storageKey', () {
      expect(PlayMode.from(shuffle: false, loop: LoopMode.off), PlayMode.order);
      expect(PlayMode.from(shuffle: false, loop: LoopMode.all), PlayMode.loopAll);
      expect(PlayMode.from(shuffle: true, loop: LoopMode.all), PlayMode.shuffle);
      expect(PlayMode.from(shuffle: true, loop: LoopMode.one), PlayMode.loopOne);

      for (final m in PlayMode.values) {
        expect(PlayMode.parse(m.storageKey), m);
        expect(m.storageKey, m.name);
      }
      expect(PlayMode.parse(null), PlayMode.order);
      expect(PlayMode.parse('bogus'), PlayMode.order);
    });
  });

  group('SleepTimerNotifier', () {
    test('start / tick / 到点触发一次 onExpire / cancel', () {
      final timer = SleepTimerNotifier();
      var expired = 0;
      timer.bind(() => expired++);

      expect(timer.state.active, isFalse);
      timer.start(5);
      expect(timer.state.active, isTrue);
      expect(timer.state.total, const Duration(minutes: 5));
      expect(timer.state.remaining, const Duration(minutes: 5));

      timer.tick(const Duration(minutes: 1));
      expect(timer.state.remaining, const Duration(minutes: 4));
      expect(timer.state.total, const Duration(minutes: 5));
      expect(expired, 0);

      timer.tick(const Duration(minutes: 4));
      expect(timer.state.active, isFalse);
      expect(timer.state.remaining, isNull);
      expect(expired, 1);

      // 已结束后继续 tick 不重复触发。
      timer.tick(const Duration(seconds: 1));
      expect(expired, 1);

      timer.start(10);
      timer.cancel();
      expect(timer.state.active, isFalse);
      timer.tick(const Duration(minutes: 10));
      expect(expired, 1);
    });

    test('start(<=0) 视为关闭', () {
      final timer = SleepTimerNotifier();
      timer.start(5);
      timer.start(0);
      expect(timer.state.active, isFalse);
      timer.start(3);
      timer.start(-2);
      expect(timer.state.active, isFalse);
    });
  });

  group('PlayerNotifier 播放模式 / 队列持久化 / 队列操作 / 睡眠定时', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late FakePlayerService fake;
    late ProviderContainer container;
    late List<Track> tracks;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      fake = FakePlayerService();
      await LibraryScanner(repo).mergeTracks([for (var i = 1; i <= 5; i++) _track(i)]);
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

    ProviderContainer newContainer(FakePlayerService service) {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('cyclePlayMode 依次切换四种模式并同步到播放器', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      expect(container.read(playerProvider).playMode, PlayMode.order);
      expect(fake.lastPlayMode, PlayMode.order);

      await player.cyclePlayMode();
      var snap = container.read(playerProvider);
      expect(snap.playMode, PlayMode.loopAll);
      expect(snap.loopMode, LoopMode.all);
      expect(snap.shuffle, isFalse);
      expect(snap.hasPrevious, isTrue);
      expect(fake.lastPlayMode, PlayMode.loopAll);

      await player.cyclePlayMode();
      snap = container.read(playerProvider);
      expect(snap.playMode, PlayMode.loopOne);
      expect(snap.loopMode, LoopMode.one);
      expect(snap.shuffle, isFalse);
      expect(fake.lastPlayMode, PlayMode.loopOne);

      await player.cyclePlayMode();
      snap = container.read(playerProvider);
      expect(snap.playMode, PlayMode.shuffle);
      expect(snap.loopMode, LoopMode.all);
      expect(snap.shuffle, isTrue);
      expect(fake.lastPlayMode, PlayMode.shuffle);

      await player.cyclePlayMode();
      snap = container.read(playerProvider);
      expect(snap.playMode, PlayMode.order);
      expect(snap.loopMode, LoopMode.off);
      expect(snap.shuffle, isFalse);
      expect(fake.lastPlayMode, PlayMode.order);
    });

    test('顺序播放到最后一首 hasNext 为 false，循环模式下为 true', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 4);
      var snap = container.read(playerProvider);
      expect(snap.hasNext, isFalse);
      expect(snap.hasPrevious, isTrue);

      await player.setPlayMode(PlayMode.loopAll);
      snap = container.read(playerProvider);
      expect(snap.hasNext, isTrue);

      await player.setPlayMode(PlayMode.order);
      expect(container.read(playerProvider).hasNext, isFalse);
    });

    test('toggleShuffle 兼容接口在随机与顺序间切换', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      await player.toggleShuffle();
      expect(container.read(playerProvider).playMode, PlayMode.shuffle);
      await player.toggleShuffle();
      expect(container.read(playerProvider).playMode, PlayMode.order);
    });

    test('队列与播放模式持久化；新会话启动恢复队列/索引/模式（不自动播放）', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await player.setPlayMode(PlayMode.loopOne);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final saved = await repo.loadPlayerState();
      expect(saved, isNotNull);
      expect(saved!.queueIds, tracks.map((t) => t.id).join(','));
      expect(saved.currentIndex, 1);
      expect(saved.loopMode, PlayMode.loopOne.storageKey);

      final fake2 = FakePlayerService();
      addTearDown(fake2.dispose);
      final c2 = newContainer(fake2);
      final player2 = c2.read(playerProvider.notifier);
      expect(await player2.restoreLastSession(), isTrue);

      final snap = c2.read(playerProvider);
      expect(snap.current?.title, 'Song 2');
      expect(snap.queue.map((t) => t.title), ['Song 1', 'Song 2', 'Song 3', 'Song 4', 'Song 5']);
      expect(snap.index, 1);
      expect(snap.playMode, PlayMode.loopOne);
      expect(snap.loopMode, LoopMode.one);
      expect(snap.position, Duration.zero);
      expect(snap.playing, isFalse);
      expect(fake2.lastQueue, hasLength(5));
      expect(fake2.lastIndex, 1);
      expect(fake2.lastPlayMode, PlayMode.loopOne);
      expect(fake2.playCalls, 0);
      expect(fake2.setQueueCalls, 1);

      // 只恢复一次：再次调用不再重设播放器队列。
      expect(await player2.restoreLastSession(), isTrue);
      expect(fake2.setQueueCalls, 1);
    });

    test('恢复上次进度与随机模式，并跳过已不在曲库的曲目', () async {
      final id1 = tracks[0].id;
      final id3 = tracks[2].id;
      await repo.savePlayerState(
        queueIds: [id1, 999999, id3],
        currentIndex: 2,
        positionMs: 42000,
        shuffle: true,
        loopMode: PlayMode.shuffle.storageKey,
      );
      final fake2 = FakePlayerService();
      addTearDown(fake2.dispose);
      final c2 = newContainer(fake2);
      final snap0 = c2.read(playerProvider);
      expect(snap0.current, isNull);

      expect(await c2.read(playerProvider.notifier).restoreLastSession(), isTrue);
      final snap = c2.read(playerProvider);
      expect(snap.queue.map((t) => t.title), ['Song 1', 'Song 3']);
      expect(snap.index, 1);
      expect(snap.current?.title, 'Song 3');
      expect(snap.position, const Duration(seconds: 42));
      expect(snap.playMode, PlayMode.shuffle);
      expect(snap.shuffle, isTrue);
      expect(snap.loopMode, LoopMode.all);
      expect(fake2.lastQueue.map((t) => t.title), ['Song 1', 'Song 3']);
      expect(fake2.lastIndex, 1);
      expect(fake2.lastSeek, const Duration(seconds: 42));
      expect(fake2.lastPlayMode, PlayMode.shuffle);
      expect(fake2.playCalls, 0);
    });

    test('队列全部失效时清空快照；无快照时返回 false', () async {
      final c0 = newContainer(FakePlayerService());
      expect(await c0.read(playerProvider.notifier).restoreLastSession(), isFalse);

      await repo.savePlayerState(
        queueIds: const [999998, 999999],
        currentIndex: 0,
        positionMs: 1000,
        shuffle: false,
        loopMode: PlayMode.order.storageKey,
      );
      final c1 = newContainer(FakePlayerService());
      expect(await c1.read(playerProvider.notifier).restoreLastSession(), isFalse);
      expect(c1.read(playerProvider).current, isNull);
      expect(await repo.loadPlayerState(), isNull);
    });

    test('addToQueue 去重并返回新增数量；playNext 移动或插入到当前曲目之后', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 1);
      final extra = const Track(
        id: 9001,
        title: 'Extra',
        artist: 'X',
        album: 'X',
        albumId: 99,
        durationMs: 1000,
        path: '/music/extra.mp3',
        artworkKey: '',
      );

      expect(await player.addToQueue([tracks[0], tracks[1], extra]), 1);
      expect(container.read(playerProvider).queue.map((t) => t.title).last, 'Extra');
      expect(await player.addToQueue([extra]), 0);
      expect(container.read(playerProvider).queue, hasLength(6));

      // playNext：把已在队尾的 Extra 移到当前曲目（Song 2）之后，当前索引不变。
      await player.playNext(extra);
      var snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 2');
      expect(snap.index, 1);
      expect(snap.queue.map((t) => t.title), ['Song 1', 'Song 2', 'Extra', 'Song 3', 'Song 4', 'Song 5']);

      // 当前曲目自身作为“下一首”时不改变队列。
      final before = snap.queue.map((t) => t.title).toList();
      await player.playNext(tracks[1]);
      expect(container.read(playerProvider).queue.map((t) => t.title), before);

      // 新的曲目插入到当前曲目之后。
      final fresh = const Track(
        id: 9002,
        title: 'Fresh',
        artist: 'Y',
        album: 'Y',
        albumId: 98,
        durationMs: 1000,
        path: '/music/fresh.mp3',
        artworkKey: '',
      );
      await player.playNext(fresh);
      expect(
        container.read(playerProvider).queue.map((t) => t.title),
        ['Song 1', 'Song 2', 'Fresh', 'Extra', 'Song 3', 'Song 4', 'Song 5'],
      );
    });

    test('removeFromQueue 调整当前索引；单曲队列不可移除', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 1);
      expect(await player.removeFromQueue(-1), isFalse);
      expect(await player.removeFromQueue(99), isFalse);

      // 移除当前曲目之前的项：当前索引前移。
      expect(await player.removeFromQueue(0), isTrue);
      var snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 2');
      expect(snap.index, 0);
      expect(snap.queue.map((t) => t.title), ['Song 2', 'Song 3', 'Song 4', 'Song 5']);

      // 移除当前曲目：切到队列中同位置的新曲目。
      expect(await player.removeFromQueue(0), isTrue);
      snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 3');
      expect(snap.index, 0);
      expect(snap.queue.map((t) => t.title), ['Song 3', 'Song 4', 'Song 5']);

      // 移除当前之后的项不影响当前。
      expect(await player.removeFromQueue(2), isTrue);
      snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 3');
      expect(snap.index, 0);
      expect(snap.queue.map((t) => t.title), ['Song 3', 'Song 4']);

      await player.playQueue([tracks[0]], 0);
      expect(await player.removeFromQueue(0), isFalse);
      expect(container.read(playerProvider).queue, hasLength(1));
    });

    test('reorder 调整队列顺序并跟随当前曲目', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      final queueOnlyBefore = fake.setQueueOnlyCalls;

      await player.reorder(0, 3);
      final snap = container.read(playerProvider);
      expect(snap.queue.map((t) => t.title), ['Song 2', 'Song 3', 'Song 1', 'Song 4', 'Song 5']);
      expect(snap.current?.title, 'Song 1');
      expect(snap.index, 2);
      expect(fake.setQueueOnlyCalls, queueOnlyBefore + 1);
      expect(fake.lastQueue.map((t) => t.title), ['Song 2', 'Song 3', 'Song 1', 'Song 4', 'Song 5']);
      expect(fake.lastIndex, 2);
    });

    test('PlayerNotifier 睡眠定时器状态：开始 / 取消 / 0 关闭', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      expect(container.read(playerProvider).sleepActive, isFalse);

      player.startSleepTimer(15);
      var snap = container.read(playerProvider);
      expect(snap.sleepMinimum, 15);
      expect(snap.sleepRemaining, 15 * 60 * 1000);
      expect(snap.sleepActive, isTrue);

      player.cancelSleepTimer();
      snap = container.read(playerProvider);
      expect(snap.sleepActive, isFalse);
      expect(snap.sleepMinimum, 0);
      expect(snap.sleepRemaining, 0);

      player.startSleepTimer(5);
      expect(container.read(playerProvider).sleepActive, isTrue);
      player.startSleepTimer(0);
      snap = container.read(playerProvider);
      expect(snap.sleepActive, isFalse);
      expect(snap.sleepMinimum, 0);
      expect(snap.sleepRemaining, 0);
    });

    // -----------------------------------------------------------------------
    // 播放链路回归：状态单一事实来源 / 进度不再因切模式重置 / 播完可重播。
    // -----------------------------------------------------------------------

    test('切换播放模式（随机/循环）不重置进度，也不打断当前曲目', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 1);
      // 模拟播放到 42 秒。
      fake.positionCtrl.add(const Duration(seconds: 42));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(playerProvider).position, const Duration(seconds: 42));

      // 开随机：just_audio 重排会再抛同一个 index 事件，进度必须保持。
      await player.setShuffleEnabled(true);
      fake.indexCtrl.add(1); // 同一曲目的重复 index 事件
      await Future<void>.delayed(Duration.zero);
      var snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 2');
      expect(snap.position, const Duration(seconds: 42));
      expect(snap.shuffle, isTrue);

      // 切循环：同样不得归零进度。
      await player.cycleLoop();
      fake.indexCtrl.add(1);
      await Future<void>.delayed(Duration.zero);
      snap = container.read(playerProvider);
      expect(snap.position, const Duration(seconds: 42));
      expect(snap.loopMode, LoopMode.all);
    });

    test('真正切歌（不同曲目）才把进度归零', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      fake.positionCtrl.add(const Duration(seconds: 30));
      await Future<void>.delayed(Duration.zero);

      fake.indexCtrl.add(2); // Song 3
      await Future<void>.delayed(Duration.zero);
      final snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 3');
      expect(snap.position, Duration.zero);
    });

    test('playing 状态只由播放器流驱动：内部 playing 与快照一致，toggle 依真实状态', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      await Future<void>.delayed(Duration.zero);
      // FakePlayerService.play() 会推 playing=true。
      expect(container.read(playerProvider).playing, isTrue);
      await player.toggle();
      expect(container.read(playerProvider).playing, isFalse);
      expect(fake.pauseCalls, greaterThan(0));
    });

    test('播完（completed）后再点播放会先归零重播', () async {
      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      await Future<void>.delayed(Duration.zero);
      // 模拟自然播完：processing=completed 且 playing=false。
      fake.processingCtrl.add(ProcessingState.completed);
      fake.playingCtrl.add(false);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(playerProvider).playing, isFalse);

      final seeksBefore = fake.lastSeek;
      await player.toggle();
      // 应触发 seek(0) 并再次 play。
      expect(fake.lastSeek, Duration.zero);
      expect(fake.lastSeek, isNot(seeksBefore));
      expect(fake.playCalls, greaterThan(1));
    });
  });
}
