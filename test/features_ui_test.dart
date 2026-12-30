import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/lyrics.dart';
import 'package:wplayer/domain/models/play_mode.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/audio/player_service.dart';
import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/search_provider.dart';
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/ui/pages/album_detail_page.dart';
import 'package:wplayer/ui/pages/artist_detail_page.dart';
import 'package:wplayer/ui/pages/home_page.dart';
import 'package:wplayer/ui/pages/now_playing_page.dart';
import 'package:wplayer/ui/pages/settings_page.dart';
import 'package:wplayer/ui/widgets/album_tile.dart';
import 'package:wplayer/ui/widgets/mini_player.dart';
import 'package:wplayer/ui/widgets/track_tile.dart';

import 'support/fake_player_service.dart';

class _FakeEq extends EqualizerChannel {
  bool enabled = false;

  @override
  Future<int> bandCount() async => 5;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<bool> setEnabled(bool value) async {
    enabled = value;
    return true;
  }

  @override
  Future<({int min, int max})> bandLevelRange() async => (min: -1500, max: 1500);

  @override
  Future<List<int>> centerFreqs() async => const [60, 230, 910, 3600, 14000];

  @override
  Future<int> bandLevel(int band) async => 0;

  @override
  Future<bool> setBandLevel(int band, int levelMb) async => true;
}

/// 假歌词加载器：避免 widget 测试里读真实文件 / 起 isolate。
class _FakeLyricsLoader extends LyricsLoader {
  LyricsResult result = LyricsResult.empty;

  @override
  Future<LyricsResult> load({required String path, String? embeddedLyrics}) async => result;
}

Track _track(
  int i, {
  required String title,
  required String artist,
  required String album,
  required int albumId,
  required String path,
  int durationMs = 60000,
  int? trackNumber,
}) =>
    Track(
      id: 0,
      title: title,
      artist: artist,
      album: album,
      albumId: albumId,
      durationMs: durationMs,
      path: path,
      artworkKey: '',
      trackNumber: trackNumber ?? i,
    );

/// 等当前 SnackBar 自动消失，避免后续 SnackBar 排在队列里不显示。
Future<void> _drainSnack(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repo;
  late FakePlayerService fake;
  late _FakeEq eq;
  late _FakeLyricsLoader lyrics;

  setUp(() async {
    db = AppDatabase(openInMemoryDatabase());
    repo = LibraryRepository(db);
    fake = FakePlayerService();
    eq = _FakeEq();
    lyrics = _FakeLyricsLoader();
    await LibraryScanner(repo).mergeTracks([
      _track(
        1,
        title: 'Song 1',
        artist: 'Artist A',
        album: 'Album One',
        albumId: 101,
        path: '/music/song1.mp3',
        durationMs: 180000,
        trackNumber: 1,
      ),
      _track(
        2,
        title: 'Song 2',
        artist: 'Artist A',
        album: 'Album One',
        albumId: 101,
        path: '/music/song2.flac',
        durationMs: 60000,
        trackNumber: 2,
      ),
      _track(
        3,
        title: 'Song 3',
        artist: 'Artist A',
        album: 'Album Two',
        albumId: 102,
        path: '/music/song3.m4a',
        durationMs: 120000,
        trackNumber: 1,
      ),
      _track(
        4,
        title: 'Song 4',
        artist: 'Artist B',
        album: 'Album Two',
        albumId: 102,
        path: '/music/song4.mp3',
        durationMs: 90000,
        trackNumber: 2,
      ),
    ]);
  });

  tearDown(() async {
    await db.close();
  });

  Widget app({Widget? home, SettingsStore? settingsStore}) => ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          equalizerChannelProvider.overrideWithValue(eq),
          lyricsLoaderProvider.overrideWithValue(lyrics),
          if (settingsStore != null) settingsStoreProvider.overrideWithValue(settingsStore),
        ],
        child: MaterialApp(home: home ?? const HomePage()),
      );

  Future<void> pumpHome(WidgetTester tester, {SettingsStore? settingsStore}) async {
    await tester.pumpWidget(app(settingsStore: settingsStore));
    await tester.pumpAndSettle();
  }

  PlaybackSnapshot readPlayer(WidgetTester tester, Type pageType) {
    final container = ProviderScope.containerOf(tester.element(find.byType(pageType)));
    return container.read(playerProvider);
  }

  group('专辑 / 歌手入口与详情页', () {
    testWidgets('专辑网格 -> 专辑详情 -> 播放全部；切换歌手列表 -> 歌手详情 -> 播放全部', (tester) async {
      await pumpHome(tester);

      await tester.tap(find.text('专辑'));
      await tester.pumpAndSettle();
      expect(find.text('Album One'), findsOneWidget);
      expect(find.text('Album Two'), findsOneWidget);
      expect(find.text('Artist A · 2 首'), findsOneWidget);
      expect(find.text('多位艺人 · 2 首'), findsOneWidget);

      await tester.tap(find.text('Album One'));
      await tester.pumpAndSettle();
      expect(find.byType(AlbumDetailPage), findsOneWidget);
      expect(find.text('播放全部'), findsOneWidget);
      expect(find.text('2 首 · 4:00'), findsOneWidget);
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.text('Song 2'), findsOneWidget);
      expect(find.text('Song 3'), findsNothing);

      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(fake.lastQueue.map((t) => t.title), ['Song 1', 'Song 2']);
      expect(fake.lastIndex, 0);

      // 返回专辑详情，再返回首页的专辑子视图。
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AlbumDetailPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);

      await tester.tap(find.text('歌手'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Artist A'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Artist B'), findsOneWidget);
      expect(find.text('3 首曲目 · 2 张专辑'), findsOneWidget);
      expect(find.text('1 首曲目 · 1 张专辑'), findsOneWidget);

      await tester.tap(find.widgetWithText(ListTile, 'Artist A'));
      await tester.pumpAndSettle();
      expect(find.byType(ArtistDetailPage), findsOneWidget);
      expect(find.text('播放全部'), findsOneWidget);
      expect(find.text('Album One'), findsWidgets);
      expect(find.text('Album Two'), findsWidgets);
      expect(find.widgetWithText(TrackTile, 'Song 1'), findsOneWidget);
      expect(find.widgetWithText(TrackTile, 'Song 3'), findsOneWidget);

      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(fake.lastQueue.map((t) => t.title), ['Song 1', 'Song 2', 'Song 3']);
      expect(fake.lastIndex, 0);
    });
  });

  group('曲库搜索、格式筛选与搜索历史', () {
    testWidgets('输入搜索、按格式筛选、清除筛选与最近搜索芯片', (tester) async {
      await pumpHome(tester);
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.text('Song 4'), findsOneWidget);
      expect(find.text('全部类型'), findsOneWidget);
      for (final ext in ['MP3', 'FLAC', 'M4A']) {
        expect(find.text(ext), findsOneWidget);
      }

      final song2 = find.widgetWithText(TrackTile, 'Song 2');
      // 搜索栏默认折叠，点击顶部搜索图标展开。
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Song 2');
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsNothing);
      expect(song2, findsOneWidget);
      expect(find.text('Song 3'), findsNothing);
      expect(find.byTooltip('清除搜索'), findsOneWidget);

      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsOneWidget);
      expect(song2, findsOneWidget);

      await tester.tap(find.text('FLAC'));
      await tester.pumpAndSettle();
      expect(song2, findsOneWidget);
      expect(find.text('Song 1'), findsNothing);
      expect(find.text('Song 3'), findsNothing);
      expect(find.text('Song 4'), findsNothing);

      // 组合条件无结果 -> 清除筛选同时清空搜索框与格式条件。
      await tester.enterText(find.byType(TextField).first, 'Song 1');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的曲目'), findsOneWidget);
      await tester.tap(find.text('清除筛选'));
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.text('Song 4'), findsOneWidget);
      expect(find.text('全部类型'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, isEmpty);

      // 提交搜索写入搜索历史；清空搜索后展示“最近搜索”芯片，点击可再次筛选。
      await tester.enterText(find.byType(TextField).first, 'Song 2');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(await repo.getSetting(kSettingSearchHistory), contains('Song 2'));

      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text('最近搜索'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, 'Song 2'), findsOneWidget);

      await tester.tap(find.widgetWithText(ActionChip, 'Song 2'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TrackTile, 'Song 2'), findsOneWidget);
      expect(find.text('Song 1'), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, 'Song 2');
    });
  });

  group('长按多选批量操作', () {
    testWidgets('全选 / 取消全部选择 / 加入队列 / 下一首播放', (tester) async {
      await pumpHome(tester);

      await tester.longPress(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 首'), findsOneWidget);
      expect(find.text('全选'), findsOneWidget);
      expect(find.text('加入我的歌单'), findsOneWidget);
      expect(find.text('加入队列'), findsOneWidget);
      expect(find.text('下一首播放'), findsOneWidget);
      expect(find.byTooltip('取消选择'), findsOneWidget);

      // 全选（4 首）后再点一次取消全部选择。
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 4 首'), findsOneWidget);
      await tester.tap(find.text('取消全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 4 首'), findsNothing);
      expect(find.text('曲库'), findsWidgets);

      // 加入队列（队列为空时把选中曲目加入并成为当前队列）。
      await tester.longPress(find.text('Song 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入队列'));
      await tester.pumpAndSettle();
      expect(find.text('已加入队列 1 首曲目'), findsOneWidget);
      var snap = readPlayer(tester, HomePage);
      expect(snap.queue.map((t) => t.title), ['Song 1']);
      expect(snap.index, 0);
      expect(find.text('已选 1 首'), findsNothing);
      await _drainSnack(tester);

      // 下一首播放：插到当前曲目之后。
      await tester.longPress(find.text('Song 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一首播放'));
      await tester.pumpAndSettle();
      expect(find.text('已将 1 首设为下一首播放'), findsOneWidget);
      snap = readPlayer(tester, HomePage);
      expect(snap.queue.map((t) => t.title), ['Song 1', 'Song 2']);
      expect(snap.current?.title, 'Song 1');
      expect(snap.index, 0);
    });

    testWidgets('批量加入我的歌单：多选 2 首、跳过重复曲目', (tester) async {
      final playlistId = await repo.createPlaylist('通勤收藏');
      await pumpHome(tester);

      await tester.longPress(find.text('Song 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Song 3'));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 首'), findsOneWidget);

      await tester.tap(find.text('加入我的歌单'));
      await tester.pumpAndSettle();
      expect(find.text('将选中的 2 首加入我的歌单'), findsOneWidget);
      await tester.tap(find.text('通勤收藏'));
      await tester.pump();
      await tester.tap(find.text('加入 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('已加入「通勤收藏」 2 首曲目'), findsOneWidget);
      expect((await repo.playlistTracks(playlistId)).map((t) => t.title), ['Song 1', 'Song 3']);
      expect(find.text('已选 2 首'), findsNothing);
      await _drainSnack(tester);

      // 重复添加：全部跳过。
      await tester.longPress(find.text('Song 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入我的歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('通勤收藏'));
      await tester.pump();
      await tester.tap(find.text('加入 (1)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('跳过 1 首重复曲目'), findsOneWidget);
      expect(await repo.playlistTracks(playlistId), hasLength(2));
    });
  });

  group('最近播放点击起播', () {
    testWidgets('最近我的歌单点击曲目直接起播并进入正在播放页', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byTooltip('最近播放'));
      await tester.pumpAndSettle();
      expect(find.text('还没有播放记录'), findsOneWidget);

      await tester.tap(find.byTooltip('曲库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Song 2'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(fake.lastQueue.map((t) => t.title), ['Song 1', 'Song 2', 'Song 3', 'Song 4']);
      expect(fake.lastIndex, 1);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('最近播放'));
      await tester.pumpAndSettle();
      expect(find.text('还没有播放记录'), findsNothing);
      expect(find.text('Song 2'), findsWidgets);

      // 点击最近我的歌单项（页面主体的列表，而不是底部迷你播放条）。
      // 当前正在播放的就是 Song 2：只打开正在播放页，不重新播放、不重置进度。
      final playsBefore = fake.playCalls;
      await tester.tap(find.text('Song 2').first);
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(fake.lastQueue.map((t) => t.title), ['Song 1', 'Song 2', 'Song 3', 'Song 4']);
      expect(fake.lastIndex, 1);
      expect(fake.playCalls, playsBefore);
    });
  });

  group('设置页', () {
    testWidgets('主题 / 强调色切换、已授权文件夹移除、清空搜索历史', (tester) async {
      final store = MemorySettingsStore();
      const folderUri = 'content://com.android.externalstorage.documents/tree/primary%3AMusic';
      await repo.addSafFolder(folderUri, displayName: '我的音乐');
      await repo.setSetting(kSettingSearchHistory, jsonEncode(['夜曲', '稻香']));

      await tester.pumpWidget(app(home: const SettingsPage(), settingsStore: store));
      await tester.pumpAndSettle();

      expect(find.text('设置'), findsOneWidget);
      expect(find.text('外观'), findsOneWidget);
      for (final label in ['青蓝', '霓裳紫', '珊瑚橙', '翡翠绿', '玫红']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('当前：青蓝 · 深色'), findsOneWidget);

      await tester.tap(find.text('浅色'));
      await tester.pumpAndSettle();
      expect(find.text('当前：青蓝 · 浅色'), findsOneWidget);
      expect(store.values[kSettingTheme], 'light');

      await tester.tap(find.text('霓裳紫'));
      await tester.pumpAndSettle();
      expect(find.text('当前：霓裳紫 · 浅色'), findsOneWidget);
      expect(store.values[kSettingAccent], 'violet');

      // 已授权文件夹列表与移除确认。
      expect(find.text('已授权的文件夹'), findsOneWidget);
      expect(find.text('我的音乐'), findsOneWidget);
      expect(find.text(folderUri), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byTooltip('移除'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('移除'));
      await tester.pumpAndSettle();
      expect(find.text('移除已授权的文件夹'), findsOneWidget);
      await tester.tap(find.text('移除'));
      await tester.pumpAndSettle();
      expect(find.text('已移除保存的文件夹'), findsOneWidget);
      expect(find.text('我的音乐'), findsNothing);
      expect(await repo.safFolders(), isEmpty);
      expect(find.textContaining('还没有保存的文件夹'), findsOneWidget);
      await _drainSnack(tester);

      // 滚动到搜索区域后清空搜索历史。
      await tester.scrollUntilVisible(
        find.text('清空搜索历史'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('已保存 2 条最近搜索'), findsOneWidget);
      await tester.tap(find.text('清空搜索历史'));
      await tester.pumpAndSettle();
      expect(find.text('已清空搜索历史'), findsOneWidget);
      expect(find.text('暂无搜索历史'), findsOneWidget);
      expect(await repo.getSetting(kSettingSearchHistory), '[]');
    });
  });

  group('正在播放页：歌词 / 播放模式 / 队列 / 睡眠定时器', () {
    testWidgets('歌词显示、来源标签、当前行高亮、点击歌词行跳转与关闭', (tester) async {
      lyrics.result = LyricsResult(
        source: LyricsSource.embedded,
        lyrics: parseLrc('[00:00.00]第一行\n[00:05.00]第二行\n[00:10.00]第三行'),
      );
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      // 封面（深色紧凑风格方形大封面，Hero 共享）与动态背景下的封面组件。
      expect(find.byType(CoverArtwork), findsWidgets);
      expect(find.byTooltip('歌词'), findsOneWidget);
      expect(find.byTooltip('均衡器'), findsOneWidget);
      expect(find.byTooltip('播放队列'), findsOneWidget);

      await tester.tap(find.byTooltip('歌词'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭歌词'), findsOneWidget);
      expect(find.text('内嵌歌词'), findsOneWidget);
      expect(find.text('第一行'), findsOneWidget);
      expect(find.text('第二行'), findsOneWidget);
      expect(find.text('第三行'), findsOneWidget);
      expect(find.text('点击歌词行可跳转到对应进度'), findsOneWidget);
      expect(tester.widget<Text>(find.text('第一行')).style?.fontWeight, FontWeight.w700);
      expect(tester.widget<Text>(find.text('第二行')).style?.fontWeight, FontWeight.w400);

      await tester.tap(find.text('第二行'));
      await tester.pumpAndSettle();
      expect(fake.lastSeek, const Duration(seconds: 5));
      expect(tester.widget<Text>(find.text('第二行')).style?.fontWeight, FontWeight.w700);
      expect(tester.widget<Text>(find.text('第一行')).style?.fontWeight, FontWeight.w400);

      await tester.tap(find.byTooltip('关闭歌词'));
      await tester.pumpAndSettle();
      expect(find.text('第二行'), findsNothing);
      expect(find.byTooltip('歌词'), findsOneWidget);
    });

    testWidgets('没有歌词时显示空态提示', (tester) async {
      lyrics.result = LyricsResult.empty;
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('歌词'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭歌词'), findsOneWidget);
      expect(find.text('暂无歌词'), findsOneWidget);
      expect(find.textContaining('同名 .lrc'), findsOneWidget);
    });

    testWidgets('点击封面进入歌词；返回键/系统返回回到封面而不是退出播放页', (tester) async {
      lyrics.result = LyricsResult(
        source: LyricsSource.embedded,
        lyrics: parseLrc('[00:00.00]第一行\n[00:05.00]第二行'),
      );
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(find.byTooltip('歌词'), findsOneWidget);

      final cover = find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.byType(Hero),
      );

      // 点击大封面 → 进入歌词界面。
      await tester.tap(cover);
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭歌词'), findsOneWidget);
      expect(find.text('第一行'), findsOneWidget);

      // 顶栏返回键 → 回到封面主视图，仍在播放页内。
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(find.byTooltip('歌词'), findsOneWidget);
      expect(find.text('第一行'), findsNothing);

      // 再次点封面进歌词，系统返回 → 同样回到封面。
      await tester.tap(cover);
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭歌词'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(find.byTooltip('歌词'), findsOneWidget);

      // 在封面主视图再按系统返回 → 才退出播放页回到首页。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(find.byType(HomePage), findsOneWidget);
    });

    testWidgets('播放模式（独立随机/循环键）切换、队列视图打开/关闭', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();

      // 初始：顺序播放（循环关、随机关）。
      expect(find.byTooltip('播放模式：顺序播放'), findsOneWidget);
      var snap = readPlayer(tester, NowPlayingPage);
      expect(snap.loopMode, LoopMode.off);
      expect(snap.shuffle, isFalse);

      // 单个模式键循环切换：顺序 -> 列表循环 -> 单曲循环 -> 随机 -> 顺序。
      await tester.tap(find.byTooltip('播放模式：顺序播放'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放模式：列表循环'), findsOneWidget);
      snap = readPlayer(tester, NowPlayingPage);
      expect(snap.loopMode, LoopMode.all);
      expect(snap.shuffle, isFalse);

      await tester.tap(find.byTooltip('播放模式：列表循环'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放模式：单曲循环'), findsOneWidget);
      snap = readPlayer(tester, NowPlayingPage);
      expect(snap.loopMode, LoopMode.one);
      expect(snap.shuffle, isFalse);

      await tester.tap(find.byTooltip('播放模式：单曲循环'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放模式：随机播放'), findsOneWidget);
      snap = readPlayer(tester, NowPlayingPage);
      expect(snap.loopMode, LoopMode.all);
      expect(snap.shuffle, isTrue);

      await tester.tap(find.byTooltip('播放模式：随机播放'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放模式：顺序播放'), findsOneWidget);
      snap = readPlayer(tester, NowPlayingPage);
      expect(snap.loopMode, LoopMode.off);
      expect(snap.shuffle, isFalse);

      // 播放队列视图（下方右侧按钮打开）。
      await tester.tap(find.byTooltip('播放队列'));
      await tester.pumpAndSettle();
      expect(find.text('播放队列（4）'), findsOneWidget);
      expect(find.text('长按拖动排序'), findsOneWidget);
      expect(find.byTooltip('清空播放列表'), findsOneWidget);
      expect(find.byTooltip('定位到正在播放'), findsOneWidget);
      expect(find.byType(Dismissible), findsWidgets);
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.text('Song 4'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放队列'), findsOneWidget);
      expect(find.byTooltip('播放模式：顺序播放'), findsOneWidget);
    });

    testWidgets('睡眠定时器：选项面板、到点自动暂停、重新设定并关闭', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.text('睡眠定时'), findsOneWidget);

      await tester.tap(find.text('睡眠定时'));
      await tester.pumpAndSettle();
      expect(find.text('睡眠定时器'), findsOneWidget);
      for (final label in ['关闭', '5 分钟后暂停播放', '15 分钟后暂停播放', '30 分钟后暂停播放', '60 分钟后暂停播放']) {
        expect(find.text(label), findsOneWidget);
      }

      await tester.tap(find.text('5 分钟后暂停播放'));
      await tester.pumpAndSettle();
      expect(find.text('将在 5 分钟后暂停播放'), findsOneWidget);
      expect(find.text('5:00 后暂停'), findsOneWidget);

      // 假时钟推进 5 分钟：定时器到点自动暂停播放并清除状态。
      final pauseBefore = fake.pauseCalls;
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(fake.pauseCalls, greaterThan(pauseBefore));
      expect(find.text('睡眠定时'), findsOneWidget);

      // 再次设定 15 分钟，然后手动关闭。
      await tester.tap(find.text('睡眠定时'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 分钟后暂停播放'));
      await tester.pumpAndSettle();
      expect(find.text('15:00 后暂停'), findsOneWidget);

      await tester.tap(find.text('15:00 后暂停'));
      await tester.pumpAndSettle();
      expect(find.text('睡眠定时器'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('睡眠定时'), findsOneWidget);
      expect(readPlayer(tester, NowPlayingPage).sleepActive, isFalse);
      await _drainSnack(tester);
      expect(find.text('已关闭睡眠定时器'), findsOneWidget);
    });
  });

  testWidgets('启动时恢复上次播放队列与进度（不自动播放）', (tester) async {
    final all = await repo.allTracks();
    await repo.savePlayerState(
      queueIds: all.map((t) => t.id).toList(),
      currentIndex: 2,
      positionMs: 30000,
      shuffle: false,
      loopMode: PlayMode.loopAll.storageKey,
    );

    await pumpHome(tester);
    final snap = readPlayer(tester, HomePage);
    expect(snap.current?.title, 'Song 3');
    expect(snap.index, 2);
    expect(snap.queue.map((t) => t.title), ['Song 1', 'Song 2', 'Song 3', 'Song 4']);
    expect(snap.position, const Duration(seconds: 30));
    expect(snap.playMode, PlayMode.loopAll);
    expect(snap.playing, isFalse);
    expect(fake.lastQueue, hasLength(4));
    expect(fake.lastIndex, 2);
    expect(fake.lastSeek, const Duration(seconds: 30));
    expect(fake.playCalls, 0);

    // 迷你播放条展示恢复出的当前曲目。
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(find.text('Song 3'), findsWidgets);
  });
}
