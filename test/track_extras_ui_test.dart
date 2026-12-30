import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/lyrics.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/services/files/file_actions.dart';
import 'package:wplayer/state/batch_provider.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/file_actions_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/ui/pages/album_detail_page.dart';
import 'package:wplayer/ui/pages/artist_detail_page.dart';
import 'package:wplayer/ui/pages/home_page.dart';
import 'package:wplayer/ui/pages/now_playing_page.dart';
import 'package:wplayer/ui/widgets/mini_player.dart';
import 'package:wplayer/ui/widgets/track_actions_ui.dart';
import 'package:wplayer/ui/widgets/track_tile.dart';

import 'support/fake_player_service.dart';

class _FakeEq extends EqualizerChannel {
  bool enabled = false;
  final Map<int, int> levels = {};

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
  Future<int> bandLevel(int band) async => levels[band] ?? 0;

  @override
  Future<bool> setBandLevel(int band, int levelMb) async {
    levels[band] = levelMb;
    return true;
  }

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

class _FakeLyricsLoader extends LyricsLoader {
  LyricsResult result = LyricsResult.empty;

  @override
  Future<LyricsResult> load({required String path, String? embeddedLyrics}) async => result;
}

class _FakeFileActions implements FileActions {
  DeleteOutcome Function(Track track) onDelete =
      (_) => const DeleteOutcome(DeleteStatus.deleted);
  ShareOutcome shareOutcome = const ShareOutcome(ShareMode.files);
  final List<String> deletedPaths = [];
  final List<List<Track>> shared = [];

  @override
  Future<DeleteOutcome> deleteTrack(Track track) async {
    final out = onDelete(track);
    if (out.deleted) deletedPaths.add(track.path);
    return out;
  }

  @override
  Future<ShareOutcome> shareTracks(List<Track> tracks) async {
    shared.add([...tracks]);
    return shareOutcome;
  }
}

Track _track(int i, {String lyrics = ''}) => Track(
      id: 0,
      title: 'Song $i',
      artist: switch ((i - 1) ~/ 4) {
        0 => 'Artist A',
        1 => 'Artist B',
        _ => 'Artist C',
      },
      album: switch ((i - 1) ~/ 4) {
        0 => 'Album One',
        1 => 'Album Two',
        _ => 'Album Three',
      },
      albumId: 101 + (i - 1) ~/ 4,
      durationMs: 60000 + i * 1000,
      path: '/music/song_$i.mp3',
      artworkKey: '',
      trackNumber: i,
      lyrics: lyrics,
    );

/// 曲目列表中的行（避免与迷你播放条中的同名标题冲突）。
Finder _row(String title) =>
    find.descendant(of: find.byType(TrackTile), matching: find.text(title));

Future<void> _tapSheetItem(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openRowMenu(WidgetTester tester, String title) async {
  final tile = find.ancestor(of: _row(title), matching: find.byType(TrackTile));
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  final button = find.descendant(of: tile, matching: find.byTooltip('歌曲菜单'));
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repo;
  late FakePlayerService fake;
  late _FakeEq eq;
  late _FakeLyricsLoader lyrics;
  late _FakeFileActions files;
  late MemorySettingsStore store;
  late List<Track> tracks;

  setUp(() async {
    db = AppDatabase(openInMemoryDatabase());
    repo = LibraryRepository(db);
    fake = FakePlayerService();
    eq = _FakeEq();
    lyrics = _FakeLyricsLoader();
    files = _FakeFileActions();
    store = MemorySettingsStore();
    await LibraryScanner(repo).mergeTracks([
      _track(1, lyrics: '[00:01.00]第一句\n[00:05.00]第二句'),
      for (var i = 2; i <= 12; i++) _track(i),
    ]);
    tracks = await repo.allTracks();
  });

  tearDown(() async {
    await db.close();
  });

  Widget app({Widget? home}) => ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          equalizerChannelProvider.overrideWithValue(eq),
          lyricsLoaderProvider.overrideWithValue(lyrics),
          fileActionsProvider.overrideWithValue(files),
          settingsStoreProvider.overrideWithValue(store),
          autoScanOnEmptyLibraryProvider.overrideWithValue(false),
        ],
        child: MaterialApp(home: home ?? const HomePage()),
      );

  Future<ProviderContainer> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(HomePage)));
  }

  Future<void> enterSelection(WidgetTester tester, List<String> titles) async {
    await tester.longPress(_row(titles.first));
    await tester.pumpAndSettle();
    for (final t in titles.skip(1)) {
      await tester.tap(_row(t));
      await tester.pumpAndSettle();
    }
  }

  Future<void> confirmDeleteInDialog(WidgetTester tester) async {
    final btn = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('删除'),
    );
    await tester.ensureVisible(btn);
    await tester.pumpAndSettle();
    await tester.tap(btn);
    await tester.pumpAndSettle();
  }

  group('长按多选与区间选择', () {
    testWidgets('长按进入选择：顶部选择栏 + 批量栏替换 Dock；单击切换勾选不播放；区间选择', (tester) async {
      final container = await pumpHome(tester);
      expect(find.byType(AppDock), findsOneWidget);
      expect(find.byType(BatchActionBar), findsNothing);

      // 长按第一首进入选择模式。
      await tester.longPress(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 首'), findsOneWidget);
      expect(find.text('全选'), findsOneWidget);
      expect(find.byTooltip('取消选择'), findsOneWidget);
      expect(find.byType(BatchActionBar), findsOneWidget);
      expect(find.byType(AppDock), findsNothing);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      // 选择模式下隐藏行尾菜单按钮，改为圆形勾选。
      expect(find.byTooltip('歌曲菜单'), findsNothing);
      // 批量栏 6 个操作（图标 + 短标签）。
      for (final label in ['下一首播放', '加入队列', '加入我的歌单', '分享', '删除', '更多']) {
        expect(
          find.descendant(of: find.byType(BatchActionBar), matching: find.text(label)),
          findsOneWidget,
          reason: label,
        );
      }

      // 单击另一行切换勾选，而不是播放。
      await tester.tap(find.text('Song 2'));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 首'), findsOneWidget);
      expect(container.read(playerProvider).current, isNull);
      expect(fake.playCalls, 0);
      expect(find.byType(NowPlayingPage), findsNothing);

      // 再点一次取消该行。
      await tester.tap(find.text('Song 2'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 首'), findsOneWidget);

      // 区间选择：首个已选（Song 1）到长按项（Song 4）之间全部勾选。
      await tester.longPress(find.text('Song 4'));
      await tester.pumpAndSettle();
      expect(find.text('已选 4 首'), findsOneWidget);
      expect(container.read(selectionProvider), {for (var i = 0; i < 4; i++) tracks[i].id});

      // 长按已选区间内的末端：从首个已选项到该项整段取消，仅剩区间外的 Song 4。
      await tester.longPress(_row('Song 3'));
      await tester.pumpAndSettle();
      expect(container.read(selectionProvider), {tracks[3].id});
      // 再长按当前首个已选项（Song 4）：整段取消，退出选择模式。
      await tester.longPress(_row('Song 4'));
      await tester.pumpAndSettle();
      expect(container.read(selectionProvider), isEmpty);
      // 选择清空后退出选择模式，Dock 回来。
      expect(find.byType(BatchActionBar), findsNothing);
      expect(find.byType(AppDock), findsOneWidget);
      expect(find.text('曲库'), findsWidgets);
    });

    testWidgets('全选 / 取消全选、关闭按钮、系统返回键、切换分类都退出选择', (tester) async {
      final container = await pumpHome(tester);
      await enterSelection(tester, ['Song 1', 'Song 2']);
      expect(find.text('已选 2 首'), findsOneWidget);

      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 12 首'), findsOneWidget);
      expect(find.text('取消全选'), findsOneWidget);
      expect(container.read(selectionProvider), {for (final t in tracks) t.id});

      await tester.tap(find.text('取消全选'));
      await tester.pumpAndSettle();
      expect(container.read(selectionProvider), isEmpty);
      expect(find.byType(AppDock), findsOneWidget);

      // 关闭按钮。
      await enterSelection(tester, ['Song 1']);
      await tester.tap(find.byTooltip('取消选择'));
      await tester.pumpAndSettle();
      expect(container.read(selectionProvider), isEmpty);

      // 系统返回键先退出选择，不退出页面。
      await enterSelection(tester, ['Song 1']);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(container.read(selectionProvider), isEmpty);
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(AppDock), findsOneWidget);

      // 切换曲库分类（歌曲 -> 专辑）也退出选择。
      await enterSelection(tester, ['Song 2']);
      await tester.tap(find.descendant(of: find.byType(HomePage), matching: find.text('专辑')));
      await tester.pumpAndSettle();
      expect(container.read(selectionProvider), isEmpty);
      expect(find.byType(AppDock), findsOneWidget);
      expect(find.text('Album One'), findsOneWidget);
    });

    testWidgets('选择模式下滚动列表仍可继续勾选', (tester) async {
      final container = await pumpHome(tester);
      await enterSelection(tester, ['Song 1']);
      await tester.drag(find.byType(ListView).last, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 首'), findsOneWidget);
      // 滚动后出现后面的歌曲，点击仍只切换勾选。
      await tester.scrollUntilVisible(
        _row('Song 10'),
        100,
        scrollable: find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)),
      );
      await tester.pumpAndSettle();
      final target = _row('Song 10');
      expect(target, findsOneWidget);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(find.text('已选 2 首'), findsOneWidget);
      expect(container.read(playerProvider).current, isNull);
    });
  });

  group('批量操作栏', () {
    testWidgets('下一首播放与加入队列：保持选中顺序、提示消息并退出选择', (tester) async {
      final container = await pumpHome(tester);
      await enterSelection(tester, ['Song 2', 'Song 3']);

      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('加入队列')));
      await tester.pumpAndSettle();
      expect(find.text('已加入队列 2 首曲目'), findsOneWidget);
      expect(container.read(playerProvider).queue.map((t) => t.title).toList(), ['Song 2', 'Song 3']);
      expect(container.read(selectionProvider), isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 队列已有 2 首：选中其中 1 首再加入队列会被跳过，并提示数量。
      await enterSelection(tester, ['Song 2']);
      await tester.tap(find.text('加入队列'));
      await tester.pumpAndSettle();
      expect(find.text('已加入队列 0 首，跳过 1 首重复曲目'), findsOneWidget);
      expect(container.read(playerProvider).queue.length, 2);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 下一首播放：按选中顺序插入到当前曲目之后。
      await enterSelection(tester, ['Song 4', 'Song 5']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('下一首播放')));
      await tester.pumpAndSettle();
      expect(find.text('已将 2 首设为下一首播放'), findsOneWidget);
      final q = container.read(playerProvider).queue.map((t) => t.title).toList();
      expect(q, ['Song 2', 'Song 4', 'Song 5', 'Song 3']);
      expect(container.read(selectionProvider), isEmpty);
    });

    testWidgets('加入我的歌单：多选我的歌单弹窗全选、已存在自动跳过并提示数量', (tester) async {
      final container = await pumpHome(tester);
      final a = await repo.createPlaylist('通勤收藏');
      await repo.addTracksToPlaylist(a, [tracks[0].id]);
      await repo.createPlaylist('运动收藏');

      await enterSelection(tester, ['Song 1', 'Song 2']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('加入我的歌单')));
      await tester.pumpAndSettle();
      expect(find.text('将选中的 2 首加入我的歌单'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      expect(find.text('加入 (0)'), findsOneWidget);

      // 全选两个我的歌单。
      await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('全选')));
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 个我的歌单'), findsOneWidget);
      await tester.tap(find.text('加入 (2)'));
      await tester.pumpAndSettle();

      // 通勤收藏 已有 Song 1（跳过 1），运动收藏 全新：共新增 3，跳过 1。
      expect(find.text('已加入 2 个我的歌单，新增 3 首，跳过 1 首重复曲目'), findsOneWidget);
      expect(container.read(selectionProvider), isEmpty);
      final list = await repo.playlists();
      final byName = {for (final p in list) p.name: p.id};
      expect((await repo.playlistTracks(byName['通勤收藏']!)).map((t) => t.title).toList(), ['Song 1', 'Song 2']);
      expect((await repo.playlistTracks(byName['运动收藏']!)).map((t) => t.title).toList(), ['Song 1', 'Song 2']);
    });

    testWidgets('加入我的歌单：弹窗内新建我的歌单并自动勾选，确认后加入', (tester) async {
      final container = await pumpHome(tester);
      await repo.createPlaylist('已有收藏');
      await enterSelection(tester, ['Song 1', 'Song 2']);
      await tester.tap(find.text('加入我的歌单'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('新建我的歌单'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('新建我的歌单'),
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), '新收藏');
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();

      expect(find.text('新收藏'), findsOneWidget);
      expect(find.text('已选择 1 个我的歌单'), findsOneWidget);
      await tester.tap(find.text('加入 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('已加入「新收藏」 2 首曲目'), findsOneWidget);
      expect(container.read(selectionProvider), isEmpty);
      final p = (await repo.playlists()).firstWhere((x) => x.name == '新收藏');
      expect((await repo.playlistTracks(p.id)).length, 2);
    });

    testWidgets('分享：可直接分享时传入选中的音频；无法授权时回退为标题 - 歌手文本', (tester) async {
      await pumpHome(tester);
      await enterSelection(tester, ['Song 1', 'Song 2']);
      files.shareOutcome = const ShareOutcome(ShareMode.files);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('分享')));
      await tester.pumpAndSettle();
      expect(find.text('已打开系统分享'), findsOneWidget);
      expect(files.shared.single.map((t) => t.path).toList(), ['/music/song_1.mp3', '/music/song_2.mp3']);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      files.shareOutcome = const ShareOutcome(ShareMode.text);
      await tester.tap(find.text('分享'));
      await tester.pumpAndSettle();
      expect(find.text('已分享歌曲信息：Song 1 - Artist A 等 2 首'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      files.shareOutcome = const ShareOutcome(ShareMode.failed, '无可用应用');
      await tester.tap(find.text('分享'));
      await tester.pumpAndSettle();
      expect(find.text('无法打开系统分享：无可用应用'), findsOneWidget);
    });

    testWidgets('批量更多（多选）：只显示通用项与扩展功能，不显示单曲专属项；播放选中', (tester) async {
      final container = await pumpHome(tester);
      await enterSelection(tester, ['Song 1', 'Song 2']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('更多')));
      await tester.pumpAndSettle();
      expect(find.text('更多操作（已选 2 首）'), findsOneWidget);
      for (final label in ['播放选中', '喜欢', '评分', '书签']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      for (final label in ['歌曲信息', '歌词', '跳到专辑', '跳到歌手']) {
        expect(find.text(label), findsNothing, reason: label);
      }

      await _tapSheetItem(tester, '播放选中');
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(container.read(playerProvider).queue.map((t) => t.title).toList(), ['Song 1', 'Song 2']);
      expect(container.read(playerProvider).current?.title, 'Song 1');
      expect(container.read(selectionProvider), isEmpty);
    });

    testWidgets('批量更多（单选）：显示歌曲信息 / 歌词（有歌词时）/ 跳到专辑 / 跳到歌手，喜欢生效', (tester) async {
      final container = await pumpHome(tester);
      await enterSelection(tester, ['Song 1']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('更多')));
      await tester.pumpAndSettle();
      expect(find.text('更多操作（已选 1 首）'), findsOneWidget);
      for (final label in ['歌曲信息', '歌词', '跳到专辑', '跳到歌手', '播放选中', '喜欢', '评分', '书签']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await _tapSheetItem(tester, '喜欢');
      expect(find.text('已喜欢 1 首'), findsOneWidget);
      expect(container.read(selectionProvider), isEmpty);
      final refreshed = (await repo.allTracks()).firstWhere((t) => t.id == tracks[0].id);
      expect(refreshed.liked, isTrue);
    });
  });

  group('单曲行尾与 ⋮ 菜单', () {
    testWidgets('行尾只有 时长 + ⋮；菜单项完整，拓展功能与底部菜单都可用', (tester) async {
      await pumpHome(tester);
      // 行尾只展示时长和歌曲菜单按钮。
      expect(find.text('1:01'), findsOneWidget);
      expect(find.byTooltip('歌曲菜单'), findsWidgets);
      expect(find.text('歌曲信息'), findsNothing);
      expect(find.text('分享'), findsNothing);

      await _openRowMenu(tester, 'Song 1');
      expect(find.text('歌曲菜单'), findsOneWidget);
      for (final label in [
        '播放',
        '下一首播放',
        '加入队列',
        '加入我的歌单',
        '喜欢',
        '评分',
        '书签',
        '分享',
        '歌曲信息',
        '歌词',
        '跳到专辑',
        '跳到歌手',
        '删除',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      // 评分 / 书签未设置时的副标题。
      expect(find.text('未评分'), findsOneWidget);
      expect(find.text('保存播放进度'), findsOneWidget);
    });

    testWidgets('喜欢（红心）切换并持久化，行内显示红心', (tester) async {
      final container = await pumpHome(tester);
      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '喜欢');
      expect(find.text('已喜欢'), findsOneWidget);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      var fresh = (await repo.allTracks()).firstWhere((t) => t.id == tracks[0].id);
      expect(fresh.liked, isTrue);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await _openRowMenu(tester, 'Song 1');
      expect(find.text('取消喜欢'), findsOneWidget);
      await _tapSheetItem(tester, '取消喜欢');
      expect(find.text('已取消喜欢'), findsOneWidget);
      fresh = (await repo.allTracks()).firstWhere((t) => t.id == tracks[0].id);
      expect(fresh.liked, isFalse);
      expect(find.byIcon(Icons.favorite), findsNothing);
      expect(container.read(playerProvider).current, isNull);
    });

    testWidgets('5 星评分：选择 3 星、行内星标、清除评分', (tester) async {
      final container = await pumpHome(tester);
      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '评分');
      expect(find.byType(AlertDialog), findsOneWidget);
      for (var i = 1; i <= 5; i++) {
        expect(find.byTooltip('$i 星'), findsOneWidget);
      }
      await tester.tap(find.byTooltip('3 星'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('已评 3 星'), findsOneWidget);
      var fresh = (await repo.allTracks()).firstWhere((t) => t.id == tracks[0].id);
      expect(fresh.rating, 3);
      expect(find.byIcon(Icons.star_rounded), findsNWidgets(3));

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await _openRowMenu(tester, 'Song 1');
      expect(find.text('★★★☆☆'), findsOneWidget);
      await _tapSheetItem(tester, '评分');
      await tester.tap(find.text('清除评分'));
      await tester.pumpAndSettle();
      expect(find.text('已清除评分'), findsOneWidget);
      fresh = (await repo.allTracks()).firstWhere((t) => t.id == tracks[0].id);
      expect(fresh.rating, 0);
      expect(find.byIcon(Icons.star_rounded), findsNothing);
      expect(container.read(playerProvider).current, isNull);
    });

    testWidgets('书签：保存当前播放进度、菜单显示已保存、从书签续播并跳转到进度、清除书签', (tester) async {
      final container = await pumpHome(tester);
      // 播放 Song 1 并推进到 0:42，再回到首页。
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      fake.positionCtrl.add(const Duration(seconds: 42));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 保存书签：当前播放曲目行尾显示跳动标记没有 ⋮，
      // 通过长按选择进入批量“更多”打开书签面板。
      await tester.longPress(_row('Song 1'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byType(BatchActionBar), matching: find.text('更多')),
      );
      await tester.pumpAndSettle();
      await _tapSheetItem(tester, '书签');
      expect(find.text('书签'), findsOneWidget);
      expect(find.text('当前进度 0:42'), findsOneWidget);
      await tester.tap(find.text('保存当前播放进度为书签'));
      await tester.pumpAndSettle();
      expect(find.text('已保存书签（0:42）'), findsOneWidget);
      var fresh = (await repo.allTracks()).firstWhere((t) => t.id == tracks[0].id);
      expect(fresh.bookmarkMs, 42000);

      // 当前播放曲目行尾显示跳动标记，没有 ⋮ 菜单：先切到 Song 2，再操作 Song 1 的菜单。
      await tester.tap(_row('Song 2'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 从书签续播。
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await _openRowMenu(tester, 'Song 1');
      expect(find.text('已保存 0:42 · 点击续播'), findsOneWidget);
      await _tapSheetItem(tester, '书签');
      expect(find.text('从 0:42 继续播放'), findsOneWidget);
      final playsBefore = fake.playCalls;
      await tester.tap(find.text('从书签续播'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(fake.lastSeek, const Duration(seconds: 42));
      expect(fake.playCalls, greaterThan(playsBefore));
      final snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 1');
      expect(snap.position, const Duration(seconds: 42));

      // 返回首页，再切到 Song 2 让 Song 1 行恢复 ⋮ 菜单后清除书签。
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(_row('Song 2'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '书签');
      expect(find.text('清除书签'), findsOneWidget);
      await tester.tap(find.text('清除书签'));
      await tester.pumpAndSettle();
      expect(find.text('已清除书签'), findsOneWidget);
      fresh = (await repo.allTracks()).firstWhere((t) => t.id == tracks[0].id);
      expect(fresh.bookmarkMs, 0);
    });

    testWidgets('歌词项只在有歌词时显示；点击打开歌词弹窗并展示歌词行', (tester) async {
      await pumpHome(tester);
      // Song 2 没有歌词：菜单不显示歌词项。
      await _openRowMenu(tester, 'Song 2');
      expect(find.text('歌词'), findsNothing);
      expect(find.text('歌曲信息'), findsOneWidget);
      // 关闭菜单。
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      // 歌词加载器有结果时显示歌词项并打开展示。
      lyrics.result = const LyricsResult(
        source: LyricsSource.embedded,
        lyrics: ParsedLyrics(lines: [LyricLine(1000, '测试歌词第一行'), LyricLine(5000, '测试歌词第二行')]),
      );
      await _openRowMenu(tester, 'Song 2');
      expect(find.text('歌词'), findsOneWidget);
      await _tapSheetItem(tester, '歌词');
      expect(find.text('歌词 · 内嵌歌词'), findsOneWidget);
      expect(find.text('测试歌词第一行'), findsOneWidget);
      expect(find.text('测试歌词第二行'), findsOneWidget);
    });

    testWidgets('歌曲信息 / 跳到专辑 / 跳到歌手', (tester) async {
      await pumpHome(tester);
      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '歌曲信息');
      expect(find.text('/music/song_1.mp3'), findsOneWidget);
      // 歌曲信息为只读底部弹窗，用系统返回关闭。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('/music/song_1.mp3'), findsNothing);

      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '跳到专辑');
      expect(find.byType(AlbumDetailPage), findsOneWidget);
      expect(find.text('Album One'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '跳到歌手');
      expect(find.byType(ArtistDetailPage), findsOneWidget);
      expect(find.text('Artist A'), findsWidgets);
    });

    testWidgets('单曲分享：无法直接分享时提示失败原因；成功时传入该曲目', (tester) async {
      await pumpHome(tester);
      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '分享');
      expect(files.shared.single.single.title, 'Song 1');
      expect(find.text('已打开系统分享'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      files.shareOutcome = const ShareOutcome(ShareMode.failed, '没有可用的分享目标');
      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '分享');
      expect(find.text('无法打开系统分享：没有可用的分享目标'), findsOneWidget);
    });

    testWidgets('单曲菜单“下一首播放 / 加入队列 / 加入我的歌单”', (tester) async {
      final container = await pumpHome(tester);
      // 先选 Song 3 作为当前曲目（播放）。
      await tester.tap(find.text('Song 3'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      // 把队列收窄为仅 Song 3，便于验证「下一首播放」插入与「加入队列」追加。
      await container.read(playerProvider.notifier).playQueue([tracks[2]], 0);
      await tester.pumpAndSettle();

      // 下一首播放 Song 5。
      await _openRowMenu(tester, 'Song 5');
      await _tapSheetItem(tester, '下一首播放');
      expect(find.text('已设为下一首播放'), findsOneWidget);
      final afterPlayNext = container.read(playerProvider).queue;
      expect(afterPlayNext.map((t) => t.title).toList(), ['Song 3', 'Song 5']);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 加入队列 Song 6。
      await _openRowMenu(tester, 'Song 6');
      await _tapSheetItem(tester, '加入队列');
      expect(find.text('已加入队列'), findsOneWidget);
      expect(container.read(playerProvider).queue.last.title, 'Song 6');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 加入我的歌单：单曲也走多选我的歌单弹窗。
      await repo.createPlaylist('目标收藏');
      await _openRowMenu(tester, 'Song 6');
      await _tapSheetItem(tester, '加入我的歌单');
      expect(find.text('将选中的 1 首加入我的歌单'), findsOneWidget);
      final cb = find.byType(CheckboxListTile);
      await tester.tap(cb);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('已加入「目标收藏」 1 首曲目'), findsOneWidget);
    });
  });

  group('真删除与回退', () {
    testWidgets('删除二次确认（写明不可恢复）；取消不删除；确认后真实删除并同步各列表', (tester) async {
      final container = await pumpHome(tester);
      final pid = await repo.createPlaylist('我的歌单');
      await repo.addTracksToPlaylist(pid, [tracks[0].id, tracks[1].id, tracks[2].id]);
      // 播放 Song 1 写入最近播放并开始播放。
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await enterSelection(tester, ['Song 1']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('删除')));
      await tester.pumpAndSettle();
      expect(find.text('删除歌曲'), findsOneWidget);
      final content = tester.widget<Text>(
        find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('不可恢复')),
      );
      expect(content.data, contains('永久删除'));
      expect(content.data, contains('删除后不可恢复'));
      expect(content.data, contains('Song 1'));

      // 取消：不删除、不调用原生。
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('取消')));
      await tester.pumpAndSettle();
      expect(files.deletedPaths, isEmpty);
      expect((await repo.allTracks()).length, 12);
      expect(container.read(selectionProvider), isNotEmpty);

      // 确认删除：真实删除本地文件并同步曲库 / 我的歌单 / 最近播放 / 队列；正在播放的曲目切到下一首。
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('删除')));
      await tester.pumpAndSettle();
      await confirmDeleteInDialog(tester);
      expect(files.deletedPaths, ['/music/song_1.mp3']);
      expect(find.text('已删除 1 首曲目'), findsOneWidget);
      expect(container.read(selectionProvider), isEmpty);
      final remaining = await repo.allTracks();
      expect(remaining.length, 11);
      expect(remaining.any((t) => t.title == 'Song 1'), isFalse);
      expect((await repo.playlistTracks(pid)).map((t) => t.title).toList(), ['Song 2', 'Song 3']);
      expect((await repo.recentTracks()).any((t) => t.title == 'Song 1'), isFalse);
      final snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 2');
      expect(snap.queue.any((t) => t.title == 'Song 1'), isFalse);
      expect(fake.lastQueue.any((t) => t.title == 'Song 1'), isFalse);
      expect(fake.playCalls, greaterThan(0));
    });

    testWidgets('批量删除多首：原生返回无权限时提示原因并提供“仅从曲库移除”与“保留在曲库”', (tester) async {
      final container = await pumpHome(tester);
      files.onDelete = (_) => const DeleteOutcome(DeleteStatus.permissionDenied, '权限不足');

      await enterSelection(tester, ['Song 1', 'Song 2']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('删除')));
      await tester.pumpAndSettle();
      expect(find.text('删除 2 首歌曲'), findsOneWidget);
      await confirmDeleteInDialog(tester);

      expect(find.text('2 首未能删除手机文件'), findsOneWidget);
      expect(find.textContaining('没有删除手机文件的权限'), findsOneWidget);
      expect(find.text('仅从曲库移除'), findsOneWidget);
      // 保留在曲库：曲库仍有 12 首，播放队列未删除；选择已清空。
      await tester.tap(find.text('保留在曲库'));
      await tester.pumpAndSettle();
      expect((await repo.allTracks()).length, 12);
      expect(container.read(selectionProvider), isEmpty);

      // 再次删除并选择“仅从曲库移除”。
      await enterSelection(tester, ['Song 1', 'Song 2']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('删除')));
      await tester.pumpAndSettle();
      await confirmDeleteInDialog(tester);
      await tester.tap(find.text('仅从曲库移除'));
      await tester.pumpAndSettle();
      expect(find.text('已从曲库移除 2 首曲目'), findsOneWidget);
      final remaining = await repo.allTracks();
      expect(remaining.length, 10);
      expect(remaining.any((t) => t.title == 'Song 1' || t.title == 'Song 2'), isFalse);
      expect(files.deletedPaths, isEmpty);
    });

    testWidgets('部分成功部分失败：先移除成功的，再询问失败项是否仅从曲库移除', (tester) async {
      final container = await pumpHome(tester);
      files.onDelete = (t) => t.title == 'Song 2'
          ? const DeleteOutcome(DeleteStatus.failed, '文件不存在')
          : const DeleteOutcome(DeleteStatus.deleted);

      await enterSelection(tester, ['Song 1', 'Song 2']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('删除')));
      await tester.pumpAndSettle();
      await confirmDeleteInDialog(tester);
      expect(find.text('1 首未能删除手机文件'), findsOneWidget);
      expect(find.textContaining('文件不存在'), findsOneWidget);
      // 成功的 Song 1 已经从曲库移除。
      var remaining = await repo.allTracks();
      expect(remaining.any((t) => t.title == 'Song 1'), isFalse);
      expect(remaining.any((t) => t.title == 'Song 2'), isTrue);
      expect(container.read(playerProvider).queue.any((t) => t.title == 'Song 1'), isFalse);
      // 保留失败项。
      await tester.tap(find.text('保留在曲库'));
      await tester.pumpAndSettle();
      remaining = await repo.allTracks();
      expect(remaining.length, 11);
      expect(remaining.any((t) => t.title == 'Song 2'), isTrue);
    });

    testWidgets('单曲菜单删除非当前曲目；删除当前曲目后停止播放并清空', (tester) async {
      final container = await pumpHome(tester);
      // 队列 [Song 1, Song 2]，当前播放 Song 2（Song 1 行尾有 ⋮ 菜单）。
      await container.read(playerProvider.notifier).playQueue([tracks[0], tracks[1]], 1);
      await tester.pumpAndSettle();

      await _openRowMenu(tester, 'Song 1');
      await _tapSheetItem(tester, '删除');
      await confirmDeleteInDialog(tester);
      expect(files.deletedPaths, ['/music/song_1.mp3']);
      expect(find.text('已删除 1 首曲目'), findsOneWidget);
      expect((await repo.allTracks()).length, 11);
      var snap = container.read(playerProvider);
      expect(snap.current?.title, 'Song 2');
      expect(snap.queue.map((t) => t.title), ['Song 2']);

      // 当前播放的 Song 2 行尾为跳动标记：通过长按多选批量删除当前曲目。
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await enterSelection(tester, ['Song 2']);
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('删除')));
      await tester.pumpAndSettle();
      await confirmDeleteInDialog(tester);
      expect(files.deletedPaths, ['/music/song_1.mp3', '/music/song_2.mp3']);
      expect((await repo.allTracks()).length, 10);
      snap = container.read(playerProvider);
      expect(snap.current, isNull);
      expect(snap.queue, isEmpty);
      expect(snap.playing, isFalse);
    });
  });

  group('详情页与最近播放的多选（SelectionHost）', () {
    testWidgets('我的歌单详情：选择栏 + 批量栏含“从我的歌单移除”；返回键先退出选择；单曲菜单也可移除', (tester) async {
      final container = await pumpHome(tester);
      final pid = await repo.createPlaylist('通勤');
      await repo.addTracksToPlaylist(pid, [tracks[0].id, tracks[1].id, tracks[2].id]);
      await tester.tap(find.byTooltip('我的歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('通勤'));
      await tester.pumpAndSettle();

      // 进入选择，批量栏多出“从我的歌单移除”。
      await tester.longPress(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 首'), findsOneWidget);
      expect(find.byType(BatchActionBar), findsOneWidget);
      expect(
        find.descendant(of: find.byType(BatchActionBar), matching: find.text('从我的歌单移除')),
        findsOneWidget,
      );

      // 系统返回先退出选择，仍在详情页。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(container.read(selectionProvider), isEmpty);
      expect(find.text('通勤'), findsWidgets);
      expect(find.text('Song 1'), findsOneWidget);

      // 批量从我的歌单移除 2 首。
      await tester.longPress(find.text('Song 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Song 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('从我的歌单移除')));
      await tester.pumpAndSettle();
      expect(find.text('已从我的歌单移除 2 首'), findsOneWidget);
      expect(find.text('Song 1'), findsNothing);
      expect(find.text('Song 2'), findsNothing);
      expect(find.text('Song 3'), findsOneWidget);
      expect(container.read(selectionProvider), isEmpty);

      // 单曲 ⋮ 菜单里也有“从我的歌单移除”。
      await _openRowMenu(tester, 'Song 3');
      expect(find.text('从我的歌单移除'), findsOneWidget);
      await _tapSheetItem(tester, '从我的歌单移除');
      expect(find.text('已从我的歌单移除'), findsOneWidget);
      expect(find.text('我的歌单为空'), findsOneWidget);
      expect((await repo.playlistTracks(pid)).isEmpty, isTrue);
    });

    testWidgets('最近播放支持长按多选与批量操作', (tester) async {
      final container = await pumpHome(tester);
      await container.read(playerProvider.notifier).playQueue(tracks, 0);
      await tester.pumpAndSettle();
      // 记录最近播放（切到 Song 2）。
      await container.read(playerProvider.notifier).playQueue(tracks, 1);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('最近播放'));
      await tester.pumpAndSettle();
      expect(_row('Song 1'), findsOneWidget);
      expect(_row('Song 2'), findsOneWidget);

      await tester.longPress(_row('Song 1'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 首'), findsOneWidget);
      expect(find.byType(BatchActionBar), findsOneWidget);
      // 全选只包含最近播放中的曲目。
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 首'), findsOneWidget);
      expect(container.read(selectionProvider), {tracks[0].id, tracks[1].id});
      // 最近播放的批量操作是「移除」（只移出最近播放），不是删除文件。
      expect(
        find.descendant(of: find.byType(BatchActionBar), matching: find.text('移除')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(BatchActionBar), matching: find.text('删除')),
        findsNothing,
      );
      await tester.tap(find.descendant(of: find.byType(BatchActionBar), matching: find.text('移除')));
      await tester.pumpAndSettle();
      expect(find.text('已从最近播放移除 2 首'), findsOneWidget);
      expect(await repo.recentTracks(), isEmpty);
      // 曲库与本地文件不受影响。
      expect((await repo.allTracks()).length, tracks.length);
    });
  });
}
