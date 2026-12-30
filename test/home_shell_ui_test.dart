import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/recent_provider.dart';
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/ui/pages/home_page.dart';
import 'package:wplayer/ui/pages/now_playing_page.dart';
import 'package:wplayer/ui/pages/playlist_detail_page.dart';
import 'package:wplayer/ui/pages/settings_page.dart';
import 'package:wplayer/ui/widgets/brand_logo.dart';
import 'package:wplayer/ui/widgets/mini_player.dart';

import 'support/fake_player_service.dart';

class _FakeEq extends EqualizerChannel {
  @override
  Future<int> bandCount() async => 5;

  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<bool> setEnabled(bool value) async => true;

  @override
  Future<({int min, int max})> bandLevelRange() async => (min: -1500, max: 1500);

  @override
  Future<List<int>> centerFreqs() async => const [60, 230, 910, 3600, 14000];

  @override
  Future<int> bandLevel(int band) async => 0;

  @override
  Future<bool> setBandLevel(int band, int levelMb) async => true;

  @override
  Future<bool> bassEnabled() async => false;

  @override
  Future<int> bassStrength() async => 0;

  @override
  Future<int> reverbPreset() async => -1;

  @override
  Future<bool> setBassEnabled(bool enabled) async => true;

  @override
  Future<bool> setBassStrength(int strength) async => true;

  @override
  Future<bool> setReverbPreset(int preset) async => true;
}

Track _track(int i, {String artworkKey = ''}) => Track(
      id: 0,
      title: 'Song $i',
      artist: 'Artist ${(i - 1) ~/ 4}',
      album: 'Album ${(i - 1) ~/ 4}',
      albumId: 101 + (i - 1) ~/ 4,
      durationMs: 60000 + i * 1000,
      path: '/music/song_$i.mp3',
      artworkKey: artworkKey,
      trackNumber: i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repo;
  late FakePlayerService fake;
  late MemorySettingsStore store;
  late List<Track> tracks;

  setUp(() async {
    db = AppDatabase(openInMemoryDatabase());
    repo = LibraryRepository(db);
    fake = FakePlayerService();
    store = MemorySettingsStore();
    await LibraryScanner(repo).mergeTracks([
      for (var i = 1; i <= 12; i++) _track(i),
    ]);
    tracks = await repo.allTracks();
  });

  tearDown(() async {
    await db.close();
  });

  Widget app() => ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          equalizerChannelProvider.overrideWithValue(_FakeEq()),
          settingsStoreProvider.overrideWithValue(store),
          autoScanOnEmptyLibraryProvider.overrideWithValue(false),
        ],
        child: const MaterialApp(home: HomePage()),
      );

  Future<ProviderContainer> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(HomePage)));
  }

  AnimatedSlide dockSlide(WidgetTester tester) {
    return tester.widget<AnimatedSlide>(
      find.ancestor(of: find.byType(AppDock), matching: find.byType(AnimatedSlide)).first,
    );
  }

  group('Dock 滚动隐藏与滑回', () {
    testWidgets('向下滚动隐藏，停止约 1s 后滑回；向上滚动立即滑回', (tester) async {
      await pumpHome(tester);
      expect(find.byType(AppDock), findsOneWidget);
      expect(dockSlide(tester).offset, Offset.zero);

      // 向下滚动（内容向上）→ Dock 隐藏。
      await tester.drag(find.byType(ListView).last, const Offset(0, -120));
      await tester.pump();
      expect(dockSlide(tester).offset, const Offset(0, 1.35));

      // 停止滚动约 1s 后自动滑回。
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump();
      expect(dockSlide(tester).offset, const Offset(0, 1.35));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(dockSlide(tester).offset, Offset.zero);

      // 再次隐藏后向上滚动立即滑回（先回到顶部，避免停在底部触发“滚到底滑回”）。
      await tester.drag(find.byType(ListView).last, const Offset(0, 400));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, -120));
      await tester.pump();
      expect(dockSlide(tester).offset, const Offset(0, 1.35));
      await tester.drag(find.byType(ListView).last, const Offset(0, 60));
      await tester.pump();
      expect(dockSlide(tester).offset, Offset.zero);
    });

    testWidgets('内容不足一屏时始终显示 Dock', (tester) async {
      await repo.deleteTracks(tracks.skip(2).map((t) => t.id));
      await pumpHome(tester);
      expect(find.text('Song 2'), findsOneWidget);
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pump();
      expect(dockSlide(tester).offset, Offset.zero);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(dockSlide(tester).offset, Offset.zero);
    });
  });

  group('迷你播放条', () {
    testWidgets('播放后显示封面/标题/控制/进度线，点击进入播放页，左右滑动切歌', (tester) async {
      final container = await pumpHome(tester);
      // 未播放时只显示导航，不显示迷你条内容。
      expect(
        find.descendant(of: find.byType(MiniPlayer), matching: find.text('Song 1')),
        findsNothing,
      );

      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      final mini = find.byType(MiniPlayer);
      expect(find.descendant(of: mini, matching: find.text('Song 1')), findsOneWidget);
      expect(find.descendant(of: mini, matching: find.byType(LinearProgressIndicator)), findsOneWidget);
      expect(find.descendant(of: mini, matching: find.byTooltip('暂停')), findsOneWidget);
      expect(find.descendant(of: mini, matching: find.byTooltip('下一首')), findsOneWidget);

      // 暂停 / 继续播放。
      await tester.tap(find.descendant(of: mini, matching: find.byTooltip('暂停')));
      await tester.pumpAndSettle();
      expect(fake.pauseCalls, greaterThan(0));
      expect(find.descendant(of: mini, matching: find.byTooltip('播放')), findsOneWidget);
      final plays = fake.playCalls;
      await tester.tap(find.descendant(of: mini, matching: find.byTooltip('播放')));
      await tester.pumpAndSettle();
      expect(fake.playCalls, greaterThan(plays));

      // 下一首按钮：调用播放器 next，索引流变化后迷你条跟随切歌。
      final nextBefore = fake.nextCalls;
      await tester.tap(find.descendant(of: mini, matching: find.byTooltip('下一首')));
      await tester.pumpAndSettle();
      expect(fake.nextCalls, greaterThan(nextBefore));
      fake.indexCtrl.add(1);
      await tester.pumpAndSettle();
      expect(container.read(playerProvider).current?.title, 'Song 2');
      expect(find.descendant(of: mini, matching: find.text('Song 2')), findsOneWidget);

      // 左滑下一首、右滑上一首。
      final nextBeforeSwipe = fake.nextCalls;
      await tester.fling(mini, const Offset(-320, 0), 1200);
      await tester.pumpAndSettle();
      expect(fake.nextCalls, greaterThan(nextBeforeSwipe));
      fake.indexCtrl.add(2);
      await tester.pumpAndSettle();
      expect(container.read(playerProvider).current?.title, 'Song 3');
      final prevBeforeSwipe = fake.previousCalls;
      await tester.fling(mini, const Offset(320, 0), 1200);
      await tester.pumpAndSettle();
      expect(fake.previousCalls, greaterThan(prevBeforeSwipe));
      fake.indexCtrl.add(1);
      await tester.pumpAndSettle();
      expect(container.read(playerProvider).current?.title, 'Song 2');

      // 整条点击进入正在播放页。
      await tester.tap(find.descendant(of: mini, matching: find.text('Song 2')));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
    });
  });

  group('我的歌单 Tab 卡片与空态', () {
    testWidgets('空态：品牌图标、说明文字与“新建我的歌单”；创建后显示卡片与数量时长', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byTooltip('我的歌单'));
      await tester.pumpAndSettle();

      expect(find.text('还没有我的歌单'), findsOneWidget);
      expect(find.text('把喜欢的歌曲整理成我的歌单，随时播放'), findsOneWidget);
      expect(find.byType(BrandLogo), findsOneWidget);
      expect(find.text('新建我的歌单'), findsOneWidget);

      await tester.tap(find.text('新建我的歌单'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), '通勤收藏');
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();

      expect(find.text('通勤收藏'), findsOneWidget);
      expect(find.text('0 首 · 0:00'), findsOneWidget);
    });

    testWidgets('卡片显示 2×2 拼贴/占位、名称与“N 首 · 总时长”，支持菜单与进入详情', (tester) async {
      // 准备两首歌带封面关键字，另一首无封面。
      await LibraryScanner(repo).mergeTracks([
        _track(101, artworkKey: 'content://art/1'),
        _track(102, artworkKey: 'content://art/2'),
        _track(103),
      ]);
      final all = await repo.allTracks();
      final byTitle = {for (final t in all) t.title: t};
      final pid = await repo.createPlaylist('通勤');
      await repo.addTracksToPlaylist(pid, [
        byTitle['Song 101']!.id,
        byTitle['Song 102']!.id,
        byTitle['Song 103']!.id,
        tracks[0].id,
      ]);
      await repo.createPlaylist('空白收藏');

      await pumpHome(tester);
      await tester.tap(find.byTooltip('我的歌单'));
      await tester.pumpAndSettle();

      expect(find.text('通勤'), findsOneWidget);
      expect(find.text('4 首 · 9:07'), findsOneWidget);
      expect(find.text('空白收藏'), findsOneWidget);
      expect(find.text('0 首 · 0:00'), findsOneWidget);
      // 有封面关键字：渲染 2 个拼贴单元格（content:// 在测试环境不可解码，回退为专辑图标占位）。
      expect(find.byIcon(Icons.album_outlined), findsNWidgets(2));
      // 无封面我的歌单：品牌占位图。
      expect(find.byType(BrandMark), findsAtLeastNWidgets(1));

      // 点击卡片进入现有详情页。
      await tester.tap(find.text('通勤'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistDetailPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 卡片尾部菜单：播放全部 / 重命名 / 删除。
      await tester.tap(find.byTooltip('更多操作').first);
      await tester.pumpAndSettle();
      expect(find.text('播放全部'), findsOneWidget);
      expect(find.text('重命名'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      // 重命名弹窗可用。
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      expect(find.text('重命名我的歌单'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '夜间通勤');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('夜间通勤'), findsOneWidget);
    });
  });

  group('播放列表 Tab', () {
    testWidgets('位于歌单与最近播放之间；显示当前播放队列，可删除与定位', (tester) async {
      expect(AppDock.tabLabels, ['曲库', '我的歌单', '播放列表', '最近播放', '设置']);

      final container = await pumpHome(tester);
      await tester.tap(find.byTooltip('播放列表'));
      await tester.pumpAndSettle();
      expect(find.text('播放列表'), findsOneWidget);
      expect(find.text('播放列表为空'), findsOneWidget);
      expect(find.byTooltip('定位到正在播放'), findsOneWidget);

      await container.read(playerProvider.notifier).playQueue(tracks, tracks.length - 1);
      await tester.pumpAndSettle();
      expect(find.text('12 首曲目'), findsOneWidget);
      expect(find.byType(ReorderableListView), findsOneWidget);
      expect(find.byIcon(Icons.drag_handle), findsWidgets);
      expect(find.byType(Dismissible), findsWidgets);

      // 左滑移除。
      await tester.drag(find.byType(Dismissible).first, const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(container.read(playerProvider).queue.length, 11);

      // 定位到当前播放曲目。
      await tester.tap(find.byTooltip('定位到正在播放'));
      await tester.pumpAndSettle();
      expect(find.byType(ReorderableListView), findsOneWidget);

      // 清空需弹窗确认：取消不清空，确认后清空并停止。
      await tester.tap(find.byTooltip('清空播放列表'));
      await tester.pumpAndSettle();
      expect(find.text('清空播放列表？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(container.read(playerProvider).queue.length, 11);

      await tester.tap(find.byTooltip('清空播放列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(container.read(playerProvider).queue, isEmpty);
      expect(container.read(playerProvider).current, isNull);
      expect(find.text('播放列表为空'), findsOneWidget);
    });
  });

  group('最近播放 Tab', () {
    testWidgets('顶部有定位与清空图标按钮，定位可滚回当前播放曲目', (tester) async {
      final container = await pumpHome(tester);
      for (final t in tracks) {
        await repo.markPlayed(t.id);
      }
      await container.read(recentPlaysProvider.notifier).refresh();
      await container.read(playerProvider.notifier).playQueue(tracks, tracks.length - 1);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('最近播放'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('定位到正在播放'), findsOneWidget);
      expect(find.byTooltip('清空最近播放'), findsOneWidget);
      expect(find.text('清空'), findsNothing);

      final scrollable = find.byType(Scrollable).last;
      await tester.drag(scrollable, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(find.byType(Scrollable).last).position.pixels,
        greaterThan(0),
      );

      await tester.tap(find.byTooltip('定位到正在播放'));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(find.byType(Scrollable).last).position.pixels,
        closeTo(0, 0.5),
      );
    });
  });

  group('设置 Tab 嵌入', () {
    testWidgets('无返回箭头，分组顺序：外观 → 音频 → 曲库与文件夹 → 搜索历史 → 更新 → 关于', (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await pumpHome(tester);
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();

      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);

      final ys = [
        for (final label in ['外观', '音频', '曲库与文件夹', '搜索历史', '更新', '关于'])
          tester.getTopLeft(find.text(label)).dy,
      ];
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]), reason: '分组顺序错误：$ys');
      }

      expect(find.text('均衡器'), findsOneWidget);
      expect(find.text('扫描本地音乐'), findsOneWidget);
      expect(find.text('清空搜索历史'), findsOneWidget);
      expect(find.text('关于 $kAppName'), findsOneWidget);
      expect(find.text('版本 $kAppVersion'), findsOneWidget);
    });
  });
}
