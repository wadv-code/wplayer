import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/core/theme/app_theme.dart';
import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/ui/pages/home_page.dart';
import 'package:wplayer/ui/pages/playlist_detail_page.dart';
import 'package:wplayer/ui/widgets/album_tile.dart';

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

Track _track(
  int i,
  String title,
  String artist,
  String album, {
  required String path,
}) =>
    Track(
      id: 0,
      title: title,
      artist: artist,
      album: album,
      albumId: 500 + i,
      durationMs: 200000 + i * 1000,
      path: path,
      artworkKey: '',
      trackNumber: i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repo;
  late FakePlayerService fake;
  late MemorySettingsStore store;

  setUp(() async {
    db = AppDatabase(openInMemoryDatabase());
    repo = LibraryRepository(db);
    fake = FakePlayerService();
    store = MemorySettingsStore();
    await LibraryScanner(repo).mergeTracks([
      _track(1, '晴天', '周杰伦', '范特西', path: '/music/qing_tian.mp3'),
      _track(2, '夜曲', '周杰伦', '叶惠美', path: '/music/ye_qu.flac'),
      _track(3, '江南', '林俊杰', '江南', path: '/music/jiang_nan.flac'),
      _track(4, '红豆', '王菲', '天空', path: '/music/hong_dou.m4a'),
      _track(5, 'Blank Space', 'Taylor Swift', '1989', path: '/music/blank_space.ogg'),
    ]);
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

  testWidgets('我的歌单 Tab 为 2 列卡片', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const names = ['通勤收藏', '运动收藏', '睡前收藏', '周末收藏'];
    for (final n in names) {
      await repo.createPlaylist(n);
    }
    await pumpHome(tester);
    await tester.tap(find.byTooltip('我的歌单'));
    await tester.pumpAndSettle();

    final grid = tester.widget<GridView>(find.byType(GridView));
    final delegate = grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2);
    expect(delegate.childAspectRatio, 0.8);
    expect(delegate.mainAxisSpacing, 10);
    expect(delegate.crossAxisSpacing, 8);

    // 直接渲染，不再使用底部卡片背景/边框。
    final gridMaterials = tester.widgetList<Material>(
      find.descendant(of: find.byType(GridView), matching: find.byType(Material)),
    );
    expect(gridMaterials.where((m) => m.color == AppColors.surface), isEmpty);

    for (final n in names) {
      expect(find.text(n), findsOneWidget, reason: n);
    }
    expect(find.byTooltip('更多操作'), findsNWidgets(4));

    // 2 列布局：前 2 张在同一行，第 3、4 张换到第二行。
    final rects = [for (final n in names) tester.getRect(find.text(n))];
    final tops = [for (final r in rects) r.top]..sort();
    final lefts = {for (final r in rects) r.left.round()};
    expect(lefts.length, 2);
    expect(tops[0], closeTo(tops[1], 0.5));
    expect(tops[2], closeTo(tops[3], 0.5));
    expect(tops[2], greaterThan(tops[0]));

    await tester.tap(find.text('通勤收藏'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistDetailPage), findsOneWidget);
  });

  testWidgets('添加歌曲抽屉：勾选框左侧小字提示已加入的歌单且不限制勾选', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final workId = await repo.createPlaylist('工作收藏');
    final commuteId = await repo.createPlaylist('通勤收藏');
    final sportId = await repo.createPlaylist('运动收藏');
    final tracks = await repo.allTracks();
    final qingtian = tracks.firstWhere((t) => t.title == '晴天');
    await repo.addTracksToPlaylist(commuteId, [qingtian.id]);
    await repo.addTracksToPlaylist(sportId, [qingtian.id]);

    await pumpHome(tester);
    await tester.tap(find.byTooltip('我的歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工作收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加曲目'));
    await tester.pumpAndSettle();

    // 已在其他歌单的歌曲显示歌单名；未加入任何歌单的歌曲显示“未加入歌单”。
    final hintFinder = find.textContaining('已加入：');
    expect(hintFinder, findsOneWidget);
    final hintText = tester.widget<Text>(hintFinder).data!;
    expect(hintText, contains('通勤收藏'));
    expect(hintText, contains('运动收藏'));
    final unjoined = find.text('未加入歌单');
    expect(unjoined, findsWidgets);
    // 已加入歌单的主题色高亮，未加入为灰色。
    final accent = ProviderScope.containerOf(
      tester.element(find.byType(PlaylistDetailPage)),
    ).read(accentColorProvider);
    expect(tester.widget<Text>(hintFinder).style?.color, accent);
    expect(tester.widget<Text>(unjoined.first).style?.color, isNot(accent));

    // 提示仅作展示，不限制勾选：点击该歌曲仍可加入当前歌单。
    await tester.tap(find.text('晴天'));
    await tester.pumpAndSettle();
    expect(find.text('添加 (1)'), findsOneWidget);
    await tester.tap(find.text('添加 (1)'));
    await tester.pumpAndSettle();
    expect((await repo.playlistTracks(workId)).map((t) => t.title), ['晴天']);
    expect((await repo.playlistTracks(commuteId)).map((t) => t.title), ['晴天']);
  });

  testWidgets('添加歌曲抽屉：搜索、类型筛选、全选当前与取消全选', (tester) async {
    final id = await repo.createPlaylist('工作收藏');
    final container = await pumpHome(tester);
    await tester.tap(find.byTooltip('我的歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工作收藏'));
    await tester.pumpAndSettle();
    expect(find.text('我的歌单为空'), findsOneWidget);

    await tester.tap(find.byTooltip('添加曲目'));
    await tester.pumpAndSettle();
    expect(find.text('添加到我的歌单'), findsOneWidget);
    expect(find.text('共 5 首'), findsOneWidget);
    expect(find.text('添加 (0)'), findsOneWidget);

    // 搜索歌手 / 专辑 / 无结果。
    await tester.enterText(find.byType(TextField), '周杰伦');
    await tester.pumpAndSettle();
    expect(find.text('共 2 首'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('夜曲'), findsOneWidget);
    expect(find.text('江南'), findsNothing);

    await tester.enterText(find.byType(TextField), '范特西');
    await tester.pumpAndSettle();
    expect(find.text('共 1 首'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('夜曲'), findsNothing);

    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.text('共 5 首'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pumpAndSettle();
    expect(find.text('共 0 首'), findsOneWidget);
    expect(find.text('没有匹配的曲目'), findsOneWidget);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();

    // 按扩展名筛选 FLAC → 全选当前，仅选中当前筛选结果。
    await tester.tap(find.text('FLAC'));
    await tester.pumpAndSettle();
    expect(find.text('共 2 首'), findsOneWidget);
    expect(find.text('夜曲'), findsOneWidget);
    expect(find.text('江南'), findsOneWidget);
    expect(find.text('晴天'), findsNothing);

    await tester.tap(find.text('全选当前'));
    await tester.pumpAndSettle();
    expect(find.text('取消全选'), findsOneWidget);
    expect(find.text('添加 (2)'), findsOneWidget);

    // 切到 MP3：晴天尚未选中 → 显示全选当前；全选后累计 3 首。
    await tester.tap(find.text('MP3'));
    await tester.pumpAndSettle();
    expect(find.text('共 1 首'), findsOneWidget);
    expect(find.text('全选当前'), findsOneWidget);
    await tester.tap(find.text('全选当前'));
    await tester.pumpAndSettle();
    expect(find.text('添加 (3)'), findsOneWidget);
    expect(find.text('取消全选'), findsOneWidget);

    // 全部类型下全选 5 首，再取消全选。
    await tester.tap(find.text('全部类型'));
    await tester.pumpAndSettle();
    expect(find.text('共 5 首'), findsOneWidget);
    expect(find.text('全选当前'), findsOneWidget);
    await tester.tap(find.text('全选当前'));
    await tester.pumpAndSettle();
    expect(find.text('添加 (5)'), findsOneWidget);
    expect(find.text('取消全选'), findsOneWidget);

    await tester.tap(find.text('取消全选'));
    await tester.pumpAndSettle();
    expect(find.text('添加 (0)'), findsOneWidget);
    expect(find.text('全选当前'), findsOneWidget);

    // 最终只添加两首 FLAC。
    await tester.tap(find.text('FLAC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选当前'));
    await tester.pumpAndSettle();
    expect(find.text('添加 (2)'), findsOneWidget);
    await tester.tap(find.text('添加 (2)'));
    await tester.pumpAndSettle();

    expect(find.text('已添加 2 首曲目'), findsOneWidget);
    final added = await repo.playlistTracks(id);
    expect(added.map((t) => t.title).toSet(), {'夜曲', '江南'});
    expect(find.text('夜曲'), findsOneWidget);
    expect(find.text('江南'), findsOneWidget);
    expect(find.text('晴天'), findsNothing);
    expect(container.read(playerProvider).current, isNull);
  });

  testWidgets('歌单详情定位当前播放：曲目在歌单内滚动到当前项，不在则不滚动', (tester) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await LibraryScanner(repo).mergeTracks([
      for (var i = 1; i <= 40; i++)
        _track(100 + i, 'Song $i', 'Artist $i', 'Album $i', path: '/music/song_$i.mp3'),
    ]);
    final longId = await repo.createPlaylist('长歌单');
    final all = await repo.allTracks();
    await repo.addTracksToPlaylist(longId, [for (final t in all) t.id]);
    final shortId = await repo.createPlaylist('短歌单');
    final qingtian = all.firstWhere((t) => t.title == '晴天');
    await repo.addTracksToPlaylist(shortId, [qingtian.id]);

    final container = await pumpHome(tester);
    await tester.tap(find.byTooltip('我的歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('长歌单'));
    await tester.pumpAndSettle();

    final locate = find.byTooltip('定位到正在播放');
    IconButton locateButton() => tester.widget<IconButton>(
          find.ancestor(of: locate, matching: find.byType(IconButton)),
        );
    expect(locateButton().onPressed, isNull);

    // 播放歌单最后一首，首屏不可见；点击定位后滚动到当前曲目。
    final playlistTracks = await repo.playlistTracks(longId);
    final lastTrack = playlistTracks.last;
    await container.read(playerProvider.notifier).playQueue(playlistTracks, playlistTracks.length - 1);
    await tester.pumpAndSettle();
    expect(locateButton().onPressed, isNotNull);
    expect(find.text(lastTrack.title), findsNothing);

    ScrollableState listScroll() => tester.state<ScrollableState>(
          find.descendant(of: find.byType(TrackListView), matching: find.byType(Scrollable)),
        );
    final before = listScroll().position.pixels;
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(listScroll().position.pixels, greaterThan(before));
    expect(find.text(lastTrack.title), findsOneWidget);

    // 当前曲目不在该歌单中：点击定位不滚动。
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('短歌单'));
    await tester.pumpAndSettle();
    final shortBefore = listScroll().position.pixels;
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(listScroll().position.pixels, shortBefore);
  });
}
