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
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/ui/pages/home_page.dart';
import 'package:wplayer/ui/pages/now_playing_page.dart';
import 'package:wplayer/ui/widgets/playing_bars.dart';
import 'package:wplayer/ui/widgets/track_tile.dart';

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

String _two(int i) => i.toString().padLeft(2, '0');

Track _track(int i) => Track(
      id: 0,
      title: 'Song ${_two(i)}',
      artist: 'Artist ${_two(i)}',
      album: 'Album ${_two(i)}',
      albumId: 1000 + i,
      durationMs: 60000 + i * 1000,
      path: '/music/song_${_two(i)}.mp3',
      artworkKey: '',
      trackNumber: i,
    );

const _sectionKey = 'ui.librarySection';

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
      for (var i = 1; i <= 60; i++) _track(i),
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

  PageController pageController(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView)).controller!;

  Finder rowTile(String title) => find.ancestor(
        of: find.descendant(of: find.byType(TrackTile), matching: find.text(title)),
        matching: find.byType(TrackTile),
      );

  testWidgets('曲库三标签用 PageView 左右滑动切换并记住上次标签', (tester) async {
    await pumpHome(tester);
    expect(pageController(tester).page, 0);

    await tester.fling(find.byType(PageView), const Offset(-500, 0), 1200);
    await tester.pumpAndSettle();
    expect(pageController(tester).page, closeTo(1, 0.01));
    expect(store.values[_sectionKey], 'albums');

    await tester.fling(find.byType(PageView), const Offset(-500, 0), 1200);
    await tester.pumpAndSettle();
    expect(pageController(tester).page, closeTo(2, 0.01));
    expect(store.values[_sectionKey], 'artists');

    // 向右滑回专辑页。
    await tester.fling(find.byType(PageView), const Offset(500, 0), 1200);
    await tester.pumpAndSettle();
    expect(pageController(tester).page, closeTo(1, 0.01));
    expect(store.values[_sectionKey], 'albums');

    // 点击顶部标签也能切换并持久化。
    await tester.tap(find.text('歌曲'));
    await tester.pumpAndSettle();
    expect(pageController(tester).page, closeTo(0, 0.01));
    expect(store.values[_sectionKey], 'songs');
  });

  testWidgets('启动时恢复上次选中的标签', (tester) async {
    await store.write(_sectionKey, 'albums');
    await pumpHome(tester);
    expect(pageController(tester).page, closeTo(1, 0.01));

    await tester.tap(find.text('歌手'));
    await tester.pumpAndSettle();
    expect(pageController(tester).page, closeTo(2, 0.01));
    expect(store.values[_sectionKey], 'artists');
  });

  testWidgets('定位当前播放：歌曲/专辑/歌手列表滚动到当前项并显示跳动标记', (tester) async {
    final container = await pumpHome(tester);

    // 没有当前曲目时定位按钮禁用。
    final locate = find.byTooltip('定位到正在播放');
    final button = tester.widget<IconButton>(
      find.ancestor(of: locate, matching: find.byType(IconButton)),
    );
    expect(button.onPressed, isNull);

    // 播放最后一首（第 60 首），使各列表的当前项都在首屏之外。
    final last = tracks.firstWhere((t) => t.title == 'Song 60');
    await container.read(playerProvider.notifier).playQueue(tracks, tracks.indexOf(last));
    await tester.pumpAndSettle();

    // 歌曲：分页加载后定位到 Song 60，当前行显示跳动标记、没有 ⋮ 菜单。
    expect(rowTile('Song 60'), findsNothing);
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(rowTile('Song 60'), findsOneWidget);
    expect(
      find.descendant(of: rowTile('Song 60'), matching: find.byType(PlayingBarsIndicator)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rowTile('Song 60'), matching: find.byTooltip('歌曲菜单')),
      findsNothing,
    );

    // 专辑：切到专辑页后首屏没有 Album 60，定位后出现且带跳动标记。
    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    expect(pageController(tester).page, closeTo(1, 0.01));
    final grid = find.byType(GridView);
    expect(
      find.descendant(of: grid, matching: find.text('Album 60')),
      findsNothing,
    );
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: grid, matching: find.text('Album 60')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: grid, matching: find.byType(PlayingBarsIndicator)),
      findsOneWidget,
    );
    final albumRect = tester.getRect(find.descendant(of: grid, matching: find.text('Album 60')));
    expect(albumRect.top, greaterThanOrEqualTo(0));
    expect(albumRect.bottom, lessThanOrEqualTo(600));

    // 歌手：切到歌手页后首屏没有 Artist 60，定位后出现且带跳动标记。
    await tester.tap(find.text('歌手'));
    await tester.pumpAndSettle();
    expect(pageController(tester).page, closeTo(2, 0.01));
    Finder artistTile() => find.ancestor(
          of: find.descendant(
            of: find.byType(PageView),
            matching: find.text('Artist 60'),
          ),
          matching: find.byType(ListTile),
        );
    expect(artistTile(), findsNothing);
    await tester.tap(locate);
    await tester.pumpAndSettle();
    expect(artistTile(), findsOneWidget);
    expect(
      find.descendant(of: artistTile(), matching: find.byType(PlayingBarsIndicator)),
      findsOneWidget,
    );
  });

  testWidgets('列表点击当前歌曲只打开播放页不重播；点击其他歌曲正常起播', (tester) async {
    final container = await pumpHome(tester);
    final index = tracks.indexWhere((t) => t.title == 'Song 05');
    expect(index, 4);
    await container.read(playerProvider.notifier).playQueue(tracks, index);
    await tester.pumpAndSettle();

    final playsBefore = fake.playCalls;
    final queueCallsBefore = fake.setQueueCalls;
    final posBefore = container.read(playerProvider).position;
    // 当前播放的 Song 05 行尾为跳动标记，而不是 ⋮ 菜单。
    expect(
      find.descendant(of: rowTile('Song 05'), matching: find.byType(PlayingBarsIndicator)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rowTile('Song 05'), matching: find.byTooltip('歌曲菜单')),
      findsNothing,
    );

    await tester.tap(rowTile('Song 05'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingPage), findsOneWidget);
    expect(fake.playCalls, playsBefore);
    expect(fake.setQueueCalls, queueCallsBefore);
    expect(fake.lastIndex, index);
    expect(container.read(playerProvider).current?.title, 'Song 05');
    expect(container.read(playerProvider).position, posBefore);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // 其他歌曲行有 ⋮ 菜单；点击后正常起播并进入播放页。
    expect(
      find.descendant(of: rowTile('Song 06'), matching: find.byTooltip('歌曲菜单')),
      findsOneWidget,
    );
    await tester.tap(rowTile('Song 06'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingPage), findsOneWidget);
    expect(fake.playCalls, greaterThan(playsBefore));
    expect(fake.lastIndex, index + 1);
    expect(container.read(playerProvider).current?.title, 'Song 06');
  });
}
