import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/ui/pages/equalizer_page.dart';
import 'package:wplayer/ui/pages/home_page.dart';
import 'package:wplayer/ui/widgets/brand_logo.dart' show AboutWPlayerDialog, BrandLogo, BrandMark, kAppName, kAppVersion;
import 'package:wplayer/ui/widgets/mini_player.dart';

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

class _FakeEq extends EqualizerChannel {
  bool enabled = false;
  bool available = true;
  final Map<int, int> levels = {};

  @override
  Future<int> bandCount() async => available ? 5 : 0;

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repo;
  late FakePlayerService fake;
  late _FakeEq eq;

  setUp(() async {
    db = AppDatabase(openInMemoryDatabase());
    repo = LibraryRepository(db);
    fake = FakePlayerService();
    eq = _FakeEq();
    await LibraryScanner(repo).mergeTracks([_track(1), _track(2), _track(3)]);
  });

  tearDown(() async {
    await db.close();
  });

  Widget app({Widget? home}) => ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          equalizerChannelProvider.overrideWithValue(eq),
        ],
        child: MaterialApp(home: home ?? const HomePage()),
      );

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
  }

  group('我的歌单 UI', () {
    testWidgets('空状态 + 新建我的歌单', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byTooltip('我的歌单'));
      await tester.pumpAndSettle();
      expect(find.text('还没有我的歌单'), findsOneWidget);
      expect(find.text('新建我的歌单'), findsOneWidget);

      await tester.tap(find.text('新建我的歌单'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '通勤收藏');
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();

      expect(find.text('通勤收藏'), findsOneWidget);
      expect(find.text('0 首 · 0:00'), findsOneWidget);
    });

    testWidgets('重命名与删除我的歌单', (tester) async {
      final id = await repo.createPlaylist('旧名字');
      await pumpHome(tester);
      await tester.tap(find.byTooltip('我的歌单'));
      await tester.pumpAndSettle();
      expect(find.text('旧名字'), findsOneWidget);

      // 重命名
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '新名字');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('新名字'), findsOneWidget);

      // 删除（带确认弹窗）
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除我的歌单'), findsOneWidget);
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.text('还没有我的歌单'), findsOneWidget);
      expect(await repo.playlistById(id), isNull);
    });

    testWidgets('详情页：添加曲目、点击播放、移除曲目', (tester) async {
      final id = await repo.createPlaylist('工作收藏');
      await pumpHome(tester);
      await tester.tap(find.byTooltip('我的歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('工作收藏'));
      await tester.pumpAndSettle();

      // 空详情页
      expect(find.text('我的歌单为空'), findsOneWidget);

      // 添加曲目（多选 2 首）
      await tester.tap(find.byTooltip('添加曲目'));
      await tester.pumpAndSettle();
      expect(find.text('添加到我的歌单'), findsOneWidget);
      await tester.tap(find.text('Song 1'));
      await tester.tap(find.text('Song 3'));
      await tester.pump();
      await tester.tap(find.text('添加 (2)'));
      await tester.pumpAndSettle();
      expect(find.text('已添加 2 首曲目'), findsOneWidget);

      final tracks = await repo.playlistTracks(id);
      expect(tracks.map((t) => t.title), ['Song 1', 'Song 3']);
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.text('Song 3'), findsOneWidget);

      // 点击曲目播放并进入正在播放页
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.text('正在播放'), findsWidgets);
      expect(fake.lastQueue.length, 2);

      // 返回详情页并移除一首（长按进入多选 → 批量栏「从我的歌单移除」）。
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Song 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从我的歌单移除'));
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsNothing);
      expect(find.text('Song 3'), findsOneWidget);
      expect((await repo.playlistTracks(id)).map((t) => t.title), ['Song 3']);
    });
  });

  group('最近播放 UI', () {
    testWidgets('播放后最近播放页展示真实数据', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byTooltip('最近播放'));
      await tester.pumpAndSettle();
      expect(find.text('还没有播放记录'), findsOneWidget);

      // 到曲库播放第 2 首（点击后进入正在播放页）
      await tester.tap(find.byTooltip('曲库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Song 2'));
      await tester.pumpAndSettle();
      expect(fake.lastIndex, 1);

      // 返回首页 → 最近播放
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('最近播放'));
      await tester.pumpAndSettle();
      expect(find.text('还没有播放记录'), findsNothing);
      // 最近我的歌单项 + 迷你播放条都会显示 Song 2。
      expect(find.text('Song 2'), findsWidgets);

      // 清空（图标按钮，无中文文案）。
      expect(find.text('清空'), findsNothing);
      await tester.tap(find.byTooltip('清空最近播放'));
      await tester.pumpAndSettle();
      expect(find.text('还没有播放记录'), findsOneWidget);
    });
  });

  group('均衡器页', () {
    testWidgets('从设置进入，切换开关与预设、拖动滑块', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('均衡器'));
      await tester.pumpAndSettle();
      expect(find.byType(EqualizerPage), findsOneWidget);
      for (final label in ['平坦', '摇滚', '流行', '爵士', '古典', '人声', '重低音', '高音增强']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('频段（5 段）'), findsOneWidget);
      expect(find.text('60 Hz'), findsOneWidget);

      // 开关（AppBar 上的总开关）。
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(eq.enabled, isTrue);
      expect(find.text('0 dB'), findsWidgets);

      // 预设「摇滚」：4/1/3 三点展开到 5 段 → [4, 3, 1, 2, 3]。
      await tester.tap(find.text('摇滚'));
      await tester.pumpAndSettle();
      expect(eq.levels, {0: 400, 1: 300, 2: 100, 3: 200, 4: 300});
      expect(find.text('+4 dB'), findsOneWidget);

      // 拖动第一个频段滑块到最大（原生范围 ±1500 → ±15 dB，状态夹紧到 ±12 dB）。
      final slider = find.byType(Slider).first;
      final rect = tester.getRect(slider);
      await tester.dragFrom(rect.center, Offset(rect.width, 0));
      await tester.pumpAndSettle();
      expect(eq.levels[0], 1200);
      expect(find.text('+12 dB'), findsWidgets);
    });

    testWidgets('正在播放页也有均衡器入口', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('均衡器'), findsWidgets);
    });
  });

  group('品牌图标', () {
    testWidgets('曲库空态展示品牌 logo', (tester) async {
      final emptyDb = AppDatabase(openInMemoryDatabase());
      addTearDown(emptyDb.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(emptyDb),
            playerServiceProvider.overrideWithValue(fake),
            equalizerChannelProvider.overrideWithValue(eq),
            autoScanOnEmptyLibraryProvider.overrideWithValue(false),
          ],
          child: const MaterialApp(home: HomePage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('曲库为空'), findsOneWidget);
      expect(find.byType(BrandLogo), findsOneWidget);
      expect(
        find.descendant(of: find.byType(BrandLogo), matching: find.byType(SvgPicture)),
        findsOneWidget,
      );
    });

    testWidgets('我的歌单空态展示品牌 logo', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byTooltip('我的歌单'));
      await tester.pumpAndSettle();
      expect(find.text('还没有我的歌单'), findsOneWidget);
      expect(find.byType(BrandLogo), findsOneWidget);
    });

    testWidgets('最近播放空态展示品牌 logo', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byTooltip('最近播放'));
      await tester.pumpAndSettle();
      expect(find.text('还没有播放记录'), findsOneWidget);
      expect(find.byType(BrandLogo), findsOneWidget);
    });

    testWidgets('均衡器页不可用空态展示品牌 logo', (tester) async {
      eq.available = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            playerServiceProvider.overrideWithValue(fake),
            equalizerChannelProvider.overrideWithValue(eq),
          ],
          child: const MaterialApp(home: EqualizerPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('均衡器暂不可用'), findsOneWidget);
      expect(find.byType(BrandLogo), findsOneWidget);
    });

    testWidgets('设置 Tab 关于项弹出品牌与版本信息', (tester) async {
      await pumpHome(tester);
      expect(find.byType(BrandLogo), findsNothing);
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('关于 $kAppName'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于 $kAppName'));
      await tester.pumpAndSettle();
      expect(find.byType(AboutWPlayerDialog), findsOneWidget);
      expect(find.byType(BrandLogo), findsOneWidget);
      expect(find.text(kAppName), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AboutWPlayerDialog),
          matching: find.text('版本 $kAppVersion'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(AboutWPlayerDialog), findsNothing);
    });

    testWidgets('迷你播放条无封面时占位使用品牌 mark', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MiniPlayer), findsOneWidget);
      expect(find.byType(BrandMark), findsOneWidget);
      // 默认音符占位不再出现。
      expect(find.byIcon(Icons.music_note), findsNothing);
    });

    testWidgets('我的歌单详情空态展示品牌 logo', (tester) async {
      final id = await repo.createPlaylist('空收藏');
      expect(id, greaterThan(0));
      await pumpHome(tester);
      await tester.tap(find.byTooltip('我的歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('空收藏'));
      await tester.pumpAndSettle();
      expect(find.text('我的歌单为空'), findsOneWidget);
      expect(find.byType(BrandLogo), findsOneWidget);
    });
  });

  testWidgets('扫描按钮调用新通道：权限通过后写入曲库', (tester) async {
    final emptyDb = AppDatabase(openInMemoryDatabase());
    addTearDown(emptyDb.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(emptyDb),
          playerServiceProvider.overrideWithValue(fake),
          equalizerChannelProvider.overrideWithValue(eq),
          autoScanOnEmptyLibraryProvider.overrideWithValue(false),
          libraryScannerProvider.overrideWithValue(
            _FakeScanner(LibraryRepository(emptyDb)),
          ),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('曲库为空'), findsOneWidget);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描本地音乐').last);
    await tester.pumpAndSettle();
    expect(find.text('已扫描 1 首曲目'), findsOneWidget);
    expect(find.text('Scanned Song'), findsOneWidget);
  });

  testWidgets('首次进入空曲库时自动请求权限并扫描', (tester) async {
    final emptyDb = AppDatabase(openInMemoryDatabase());
    addTearDown(emptyDb.close);
    final scanner = _FakeScanner(LibraryRepository(emptyDb));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(emptyDb),
          playerServiceProvider.overrideWithValue(fake),
          equalizerChannelProvider.overrideWithValue(eq),
          autoScanOnEmptyLibraryProvider.overrideWithValue(true),
          libraryScannerProvider.overrideWithValue(scanner),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(scanner.ensureCalls, 1);
    expect(find.text('Scanned Song'), findsOneWidget);
    expect(find.text('已扫描 1 首曲目'), findsOneWidget);
  });

  testWidgets('空曲库切换 Tab 再回来不会重复自动扫描（只请求一次权限）', (tester) async {
    final emptyDb = AppDatabase(openInMemoryDatabase());
    addTearDown(emptyDb.close);
    final scanner = _FakeScanner(LibraryRepository(emptyDb));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(emptyDb),
          playerServiceProvider.overrideWithValue(fake),
          equalizerChannelProvider.overrideWithValue(eq),
          autoScanOnEmptyLibraryProvider.overrideWithValue(true),
          libraryScannerProvider.overrideWithValue(scanner),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(scanner.ensureCalls, 1);
    await tester.tap(find.byTooltip('我的歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('曲库'));
    await tester.pumpAndSettle();
    expect(scanner.ensureCalls, 1);
  });
}

/// 假扫描器：不走平台通道，直接写入一首曲目。
class _FakeScanner extends LibraryScanner {
  _FakeScanner(super.repo);

  int ensureCalls = 0;

  @override
  Future<bool> ensurePermission() async {
    ensureCalls++;
    return true;
  }

  @override
  Future<ScanResult> scanWithResult() async {
    if (!await ensurePermission()) return const ScanFailure(ScanErrorKind.noPermission);
    return ScanSuccess(await scan());
  }

  @override
  Future<int> scan() async {
    final rows = LibraryScanner.rowsFromSongs(const [
      MediaSong(
        title: 'Scanned Song',
        artist: 'A',
        album: 'Al',
        albumId: 1,
        duration: 1000,
        data: '/m/scanned.mp3',
        track: 1,
      ),
    ]);
    return repo.upsertTracks(rows);
  }
}
