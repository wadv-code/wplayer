import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/core/theme/app_theme.dart';
import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/lyrics.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/ui/pages/home_page.dart';
import 'package:wplayer/ui/pages/now_playing_page.dart';
import 'package:wplayer/ui/widgets/mini_player.dart';
import 'package:wplayer/ui/widgets/now_playing_route.dart';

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

class _FakeLyricsLoader extends LyricsLoader {
  @override
  Future<LyricsResult> load({required String path, String? embeddedLyrics}) async =>
      LyricsResult.empty;
}

Track _track(int i) => Track(
      id: 0,
      title: 'Song $i',
      artist: 'Artist A',
      album: 'Album One',
      albumId: 101,
      durationMs: 180000,
      path: '/music/song_$i.mp3',
      artworkKey: '',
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
    await LibraryScanner(repo).mergeTracks([for (var i = 1; i <= 5; i++) _track(i)]);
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
          lyricsLoaderProvider.overrideWithValue(_FakeLyricsLoader()),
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

  Finder heroFinder() => find.byWidgetPredicate(
        (w) => w is Hero && w.tag == kNowPlayingCoverHeroTag,
      );

  group('正在播放页转场与界面', () {
    testWidgets('标准页面跳转（MaterialPageRoute）；封面 Hero 共享；顶栏/控制/喜欢与收起', (tester) async {
      final container = await pumpHome(tester);
      expect(heroFinder(), findsNothing);

      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);

      final route = ModalRoute.of(tester.element(find.byType(NowPlayingPage)));
      // 已去自定义转场，回到标准 MaterialPageRoute（平台默认动画）。
      expect(route, isA<MaterialPageRoute<void>>());
      expect(route!.opaque, isTrue);

      // 正在播放页与迷你条共享 Hero tag，页面内恰好一个大封面 Hero。
      expect(
        find.descendant(of: find.byType(NowPlayingPage), matching: heroFinder()),
        findsOneWidget,
      );

      // 顶栏入口与播放控制。
      for (final tip in ['歌曲信息', '歌词', '均衡器', '播放队列', '收起', '上一首', '下一首']) {
        expect(find.byTooltip(tip), findsOneWidget, reason: tip);
      }
      expect(find.text('正在播放'), findsOneWidget);
      expect(find.text('Song 1'), findsOneWidget);

      // 播放 / 暂停。
      expect(find.byTooltip('暂停'), findsOneWidget);
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      expect(fake.pauseCalls, greaterThan(0));
      expect(container.read(playerProvider).playing, isFalse);
      expect(find.byTooltip('播放'), findsOneWidget);
      final plays = fake.playCalls;
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(fake.playCalls, greaterThan(plays));
      expect(find.byTooltip('暂停'), findsOneWidget);

      // 喜欢（红心）持久化并切换图标。
      expect(find.byTooltip('喜欢'), findsOneWidget);
      await tester.tap(find.byTooltip('喜欢'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('取消喜欢'), findsOneWidget);
      final fresh = (await repo.allTracks()).firstWhere((t) => t.id == tracks[0].id);
      expect(fresh.liked, isTrue);

      // 播放队列视图切换（队列按钮位于下方右侧，返回键回到封面）。
      await tester.tap(find.byTooltip('播放队列'));
      await tester.pumpAndSettle();
      expect(find.text('长按拖动排序'), findsOneWidget);
      expect(find.textContaining('播放队列（'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放队列'), findsOneWidget);

      // 收起按钮返回首页，迷你条仍在且带同一个 Hero。
      await tester.tap(find.byTooltip('收起'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.descendant(of: find.byType(MiniPlayer), matching: heroFinder()), findsOneWidget);
    });

    testWidgets('拖动进度条期间不 seek，松手后才跳转一次', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);

      final sliderFinder = find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.byType(Slider),
      ).first;
      final initial = tester.widget<Slider>(sliderFinder).value;
      expect(fake.lastSeek, isNull);

      final gesture = await tester.startGesture(tester.getCenter(sliderFinder));
      await tester.pump();
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      // 拖动过程中仅更新滑块预览，不触发播放器 seek。
      expect(fake.lastSeek, isNull);
      expect(tester.widget<Slider>(sliderFinder).value, isNot(initial));

      await gesture.up();
      await tester.pumpAndSettle();
      // 松手后只跳转一次到最终位置。
      expect(fake.lastSeek, isNotNull);
      expect(fake.lastSeek!.inMilliseconds, greaterThan(0));
    });
  });

  group('正在播放页浅色模式', () {
    testWidgets('浅色主题下背景以白色为基底（不再是深色）', (tester) async {
      final container = await pumpHome(tester);
      await container.read(playerProvider.notifier).playQueue(tracks, 0);
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: const NowPlayingPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);

      final decorations = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(NowPlayingPage),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((d) => d.decoration)
          .whereType<BoxDecoration>()
          .toList();
      expect(
        decorations.any(
          (d) => d.gradient is LinearGradient &&
              (d.gradient! as LinearGradient).colors.contains(Colors.white),
        ),
        isTrue,
      );
      expect(decorations.any((d) => d.color == AppColors.background), isFalse);
    });
  });

  group('正在播放页下滑收起', () {
    testWidgets('小幅下滑未超过阈值弹回并保持页面；超过阈值则收起返回首页', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('Song 1'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);

      final disc = find.descendant(
        of: find.byType(NowPlayingPage),
        matching: find.byWidgetPredicate(
          (w) => w is Hero && w.tag == kNowPlayingCoverHeroTag,
        ),
      );
      expect(disc, findsOneWidget);
      final center = tester.getCenter(disc);

      // 小幅缓慢下滑 70dp：低于 110dp 且速度较低 → 弹回。
      final g1 = await tester.startGesture(center);
      await g1.moveBy(const Offset(0, 35));
      await tester.pump(const Duration(milliseconds: 200));
      await g1.moveBy(const Offset(0, 35));
      await tester.pump(const Duration(milliseconds: 200));
      await g1.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);

      // 超过阈值（130dp）→ 收起返回首页。
      final g2 = await tester.startGesture(center);
      await g2.moveBy(const Offset(0, 70));
      await tester.pump();
      await g2.moveBy(const Offset(0, 60));
      await tester.pump();
      await g2.up();
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(find.byType(HomePage), findsOneWidget);

      // 再次从迷你条进入并验证返回键仍可退出。
      await tester.tap(find.descendant(of: find.byType(MiniPlayer), matching: find.text('Song 1')));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingPage), findsNothing);
      expect(find.byType(HomePage), findsOneWidget);
    });
  });
}
