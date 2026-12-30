import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/recent_provider.dart';

import 'support/fake_player_service.dart';

Track _track(int i) => Track(
      id: 0,
      title: 'Song $i',
      artist: 'Artist $i',
      album: 'Album $i',
      albumId: i,
      durationMs: 60000,
      path: '/music/$i.mp3',
      artworkKey: '',
      trackNumber: i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakePlayerService fake;
  late ProviderContainer container;

  setUp(() async {
    db = AppDatabase(openInMemoryDatabase());
    fake = FakePlayerService();
    final scanner = LibraryScanner(LibraryRepository(db));
    await scanner.mergeTracks([_track(1), _track(2), _track(3)]);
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

  test('playQueue 启动播放并写入最近播放', () async {
    final tracks = await container.read(libraryProvider.future);
    expect(tracks, hasLength(3));

    await container.read(playerProvider.notifier).playQueue(tracks, 1);
    final snap = container.read(playerProvider);
    expect(snap.current?.title, 'Song 2');
    expect(snap.queueLength, 3);
    expect(snap.index, 1);
    expect(snap.queue.map((t) => t.title), ['Song 1', 'Song 2', 'Song 3']);
    expect(fake.lastQueue.length, 3);
    expect(fake.lastIndex, 1);
    expect(fake.playCalls, 1);

    // markPlayed 异步写入 recent_plays，最近播放 provider 自动刷新。
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final recent = await container.read(libraryRepositoryProvider).recentTracks();
    expect(recent.single.title, 'Song 2');
    // 直接初始读取 recentPlaysProvider 也能拿到真实数据（provider 构建时读取 recent_plays）。
    final fresh = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(fresh.dispose);
    expect((await fresh.read(recentPlaysProvider.future)).single.title, 'Song 2');
  });

  test('连续切歌更新最近播放顺序，同一首只保留最新一条', () async {
    final tracks = await container.read(libraryProvider.future);
    await container.read(playerProvider.notifier).playQueue(tracks, 0);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await container.read(playerProvider.notifier).playQueue(tracks, 2);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await container.read(playerProvider.notifier).playQueue(tracks, 0);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    final recent = await container.read(libraryRepositoryProvider).recentTracks();
    expect(recent.map((t) => t.title), ['Song 1', 'Song 3']);
  });

  test('toggle 在播放/暂停之间切换', () async {
    final player = container.read(playerProvider.notifier);
    final tracks = await container.read(libraryProvider.future);
    await player.playQueue(tracks, 0);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(container.read(playerProvider).playing, isTrue);
    await player.toggle();
    expect(container.read(playerProvider).playing, isFalse);
    expect(fake.pauseCalls, 1);
  });

  test('clear 清空最近播放', () async {
    final tracks = await container.read(libraryProvider.future);
    await container.read(playerProvider.notifier).playQueue(tracks, 0);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await container.read(recentPlaysProvider.notifier).clear();
    expect(container.read(recentPlaysProvider).value, isEmpty);
  });
}
