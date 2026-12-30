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
import 'package:wplayer/ui/pages/home_page.dart';

import 'support/fake_player_service.dart';

/// 假均衡器通道：测试里避免触碰原生 AudioFx。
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

/// 可编程的权限网关。
class _FakePermission implements PermissionGateway {
  _FakePermission({this.granted = false, this.grantOnRequest = true, this.permanentlyDenied = false});

  bool granted;
  bool grantOnRequest;
  bool permanentlyDenied;
  bool settingsOpened = false;

  @override
  Future<bool> isGranted() async => granted;

  @override
  Future<bool> request() async {
    if (grantOnRequest) granted = true;
    return granted;
  }

  @override
  Future<bool> isPermanentlyDenied() async => permanentlyDenied;

  @override
  Future<bool> openAppSettings() async {
    settingsOpened = true;
    return true;
  }
}

/// 可编程的扫描器：控制 scanWithResult 的返回值与耗时。
class _ScriptedScanner extends LibraryScanner {
  _ScriptedScanner(
    super.repo, {
    super.permission,
    this.delay = Duration.zero,
    this.rows = const [],
  });

  ScanResult result = const ScanSuccess(0);
  Duration delay;
  final List<MediaSong> rows;
  int scanCalls = 0;

  @override
  Future<ScanResult> scanWithResult() async {
    scanCalls++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final r = result;
    if (r is ScanSuccess) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final n = await repo.upsertTracks(LibraryScanner.rowsFromSongs(rows, now: now));
      // 脚本化数量：仅当 rows 非空时覆盖，否则以 result.count 为准。
      return rows.isEmpty ? r : ScanSuccess(n);
    }
    return r;
  }
}

/// 假的 SAF 选择器。
class _FakeFolderPicker implements FolderPicker {
  _FakeFolderPicker({this.folderResult, this.filesResult, this.fling, this.persistedResults = const {}});

  MediaFolderPick? folderResult;
  MediaFolderPick? filesResult;
  ScanChannelException? fling;

  /// 按 tree URI 返回持久化目录的重扫结果；不在表里 / 值为 null 视为权限已撤销。
  final Map<String, MediaFolderPick?> persistedResults;
  final List<String> persistedCalls = [];
  int folderCalls = 0;
  int fileCalls = 0;

  @override
  Future<MediaFolderPick?> pickAndScanFolder() async {
    folderCalls++;
    if (fling != null) throw fling!;
    return folderResult;
  }

  @override
  Future<MediaFolderPick?> pickAudioFiles() async {
    fileCalls++;
    if (fling != null) throw fling!;
    return filesResult;
  }

  @override
  Future<MediaFolderPick?> scanPersistedFolder(String treeUri) async {
    persistedCalls.add(treeUri);
    return persistedResults[treeUri];
  }
}

/// 需要 SAF 文件夹在刷新时重扫的测试可访问 _FakeFolderPicker.
FakeFolderPickerForTest newFakeFolderPicker({
  MediaFolderPick? folderResult,
  MediaFolderPick? filesResult,
  ScanChannelException? fling,
  Map<String, MediaFolderPick?> persistedResults = const {},
}) =>
    _FakeFolderPicker(
      folderResult: folderResult,
      filesResult: filesResult,
      fling: fling,
      persistedResults: persistedResults,
    );

typedef FakeFolderPickerForTest = FolderPicker;

ScannedAudioEntry _entry(String path, {String? title, String? artist}) => ScannedAudioEntry(
      path: path,
      title: title,
      artist: artist ?? '歌手',
      album: '专辑',
      durationMs: 60000,
    );

Track _track(int i) => Track(
      id: 0,
      title: 'Existing Song $i',
      artist: 'Artist',
      album: 'Album',
      albumId: i,
      durationMs: 60000,
      path: '/music/existing_$i.mp3',
      artworkKey: '',
      trackNumber: i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repo;
  late FakePlayerService player;
  late _FakeEq eq;

  setUp(() {
    db = AppDatabase(openInMemoryDatabase());
    repo = LibraryRepository(db);
    player = FakePlayerService();
    eq = _FakeEq();
  });

  tearDown(() => db.close());

  Widget app({required LibraryScanner scanner, FolderPicker? picker}) {
    return ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        libraryScannerProvider.overrideWithValue(scanner),
        playerServiceProvider.overrideWithValue(player),
        equalizerChannelProvider.overrideWithValue(eq),
        autoScanOnEmptyLibraryProvider.overrideWithValue(true),
        if (picker != null) folderPickerProvider.overrideWithValue(picker),
      ],
      child: const MaterialApp(home: HomePage()),
    );
  }

  group('空态入口', () {
    testWidgets('空曲库显示大按钮「添加歌曲 / 扫描本地音乐」，点击触发目录选择并入库', (tester) async {
      final perm = _FakePermission(granted: true);
      final scanner = _ScriptedScanner(repo, permission: perm)
        ..result = const ScanFailure(ScanErrorKind.channelError, message: 'MEDIA_STORE_ERROR');
      final picker = _FakeFolderPicker(
        folderResult: MediaFolderPick(entries: [
          _entry('/storage/emulated/0/QQMusic/song1.mp3', title: 'QQ 歌曲'),
          _entry('/storage/emulated/0/QQMusic/song2.flac'),
        ]),
      );
      await tester.pumpWidget(app(scanner: scanner, picker: picker));
      await tester.pumpAndSettle();

      // 首次进入为空时自动请求权限并扫描一次（这里通道异常，要给出原因提示与设置引导）。
      expect(scanner.scanCalls, 1);
      expect(find.textContaining('扫描通道异常'), findsOneWidget);
      expect(find.text('去设置'), findsOneWidget);

      expect(find.text('曲库为空'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '添加歌曲 / 扫描本地音乐'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '扫描本地音乐'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '添加文件'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '添加歌曲 / 扫描本地音乐'));
      await tester.pumpAndSettle();
      expect(picker.folderCalls, 1);
      expect(find.text('已添加 2 首曲目'), findsOneWidget);
      expect(find.text('QQ 歌曲'), findsOneWidget);
      // 第二个条目没有 title，回退为文件名。
      expect(find.text('song2'), findsOneWidget);
    });

    testWidgets('空曲库首次进入自动请求权限并扫描：成功则直接展示曲目', (tester) async {
      final perm = _FakePermission(granted: false, grantOnRequest: true);
      final scanner = _ScriptedScanner(
        repo,
        permission: perm,
        rows: const [
          MediaSong(title: 'Found Song', data: '/storage/emulated/0/Music/found.mp3', duration: 1000),
        ],
      );
      await tester.pumpWidget(app(scanner: scanner));
      await tester.pumpAndSettle();
      expect(scanner.scanCalls, 1);
      expect(find.text('Found Song'), findsOneWidget);
      expect(find.text('曲库为空'), findsNothing);
    });

    testWidgets('空态「添加文件」走多选文件并入库', (tester) async {
      final perm = _FakePermission(granted: true);
      final scanner = _ScriptedScanner(repo, permission: perm);
      final picker = _FakeFolderPicker(
        filesResult: const MediaFolderPick(entries: [
          ScannedAudioEntry(path: '/storage/emulated/0/Download/a.mp3', title: 'A', durationMs: 180000),
        ]),
      );
      await tester.pumpWidget(app(scanner: scanner, picker: picker));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, '添加文件'));
      await tester.pumpAndSettle();
      expect(picker.fileCalls, 1);
      expect(find.text('已添加 1 首曲目'), findsOneWidget);
      // 曲目行的标题 + 封面占位字母都会显示 'A'。
      expect(find.text('A'), findsWidgets);
    });
  });

  group('工具栏与提示', () {
    testWidgets('已有曲目时不自动扫描；工具栏扫描显示 loading、成功数量并入库', (tester) async {
      await LibraryScanner(repo).mergeTracks([_track(1)]);
      final perm = _FakePermission(granted: true);
      final scanner = _ScriptedScanner(
        repo,
        permission: perm,
        delay: const Duration(milliseconds: 300),
        rows: const [MediaSong(title: '新歌', data: '/m/new.mp3')],
      );
      await tester.pumpWidget(app(scanner: scanner));
      await tester.pumpAndSettle();
      expect(scanner.scanCalls, 0);

      expect(find.byTooltip('更多'), findsOneWidget);
      expect(find.byTooltip('搜索'), findsOneWidget);

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫描本地音乐'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // 扫描进行中：工具栏出现进度圈，页面顶部显示状态条。
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      expect(find.text('正在扫描本地音乐…'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(scanner.scanCalls, 1);
      expect(find.text('已扫描 1 首曲目'), findsOneWidget);
      expect(find.text('新歌'), findsOneWidget);
    });

    testWidgets('工具栏「添加歌曲」菜单可添加文件夹与文件', (tester) async {
      await LibraryScanner(repo).mergeTracks([_track(1)]);
      final perm = _FakePermission(granted: true);
      final scanner = _ScriptedScanner(repo, permission: perm);
      final picker = _FakeFolderPicker(
        folderResult: MediaFolderPick(entries: [_entry('/m/folder_song.mp3', title: 'Folder Song')]),
        filesResult: const MediaFolderPick(entries: [
          ScannedAudioEntry(path: '/m/file_song.opus', title: 'File Song', durationMs: 1000),
        ]),
      );
      await tester.pumpWidget(app(scanner: scanner, picker: picker));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('添加文件夹（推荐）'), findsOneWidget);
      await tester.tap(find.text('添加文件夹（推荐）'));
      await tester.pumpAndSettle();
      expect(picker.folderCalls, 1);
      expect(find.text('Folder Song'), findsOneWidget);

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加文件'));
      await tester.pumpAndSettle();
      expect(picker.fileCalls, 1);
      expect(find.text('File Song'), findsOneWidget);
    });

    testWidgets('无权限：提示原因并可点「去设置」', (tester) async {
      final perm = _FakePermission(granted: false, grantOnRequest: false);
      final scanner = _ScriptedScanner(repo, permission: perm)
        ..result = const ScanFailure(ScanErrorKind.noPermission);
      await tester.pumpWidget(app(scanner: scanner));
      await tester.pumpAndSettle();
      expect(find.textContaining('未获得读取音频的权限'), findsOneWidget);
      await tester.tap(find.text('去设置'));
      await tester.pumpAndSettle();
      expect(perm.settingsOpened, isTrue);
    });

    testWidgets('权限被永久拒绝：提示去系统设置手动开启', (tester) async {
      final perm = _FakePermission(granted: false, grantOnRequest: false, permanentlyDenied: true);
      final scanner = _ScriptedScanner(repo, permission: perm)
        ..result = const ScanFailure(ScanErrorKind.permissionPermanentlyDenied);
      await tester.pumpWidget(app(scanner: scanner));
      await tester.pumpAndSettle();
      expect(find.textContaining('已被永久拒绝'), findsOneWidget);
      expect(find.text('去设置'), findsOneWidget);
    });

    testWidgets('扫描成功但 0 首：明确提示未找到，而不是静默', (tester) async {
      final perm = _FakePermission(granted: true);
      final scanner = _ScriptedScanner(repo, permission: perm)..result = const ScanSuccess(0);
      await tester.pumpWidget(app(scanner: scanner));
      await tester.pumpAndSettle();
      expect(find.textContaining('没有找到音乐'), findsOneWidget);
      expect(find.text('曲库为空'), findsOneWidget);
    });

    testWidgets('添加文件夹失败：提示原因', (tester) async {
      final perm = _FakePermission(granted: true);
      final scanner = _ScriptedScanner(repo, permission: perm);
      final picker = _FakeFolderPicker(fling: const ScanChannelException('PERMISSION_DENIED'));
      await tester.pumpWidget(app(scanner: scanner, picker: picker));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加文件夹（推荐）'));
      await tester.pumpAndSettle();
      expect(find.textContaining('无法读取所选文件夹'), findsOneWidget);
      expect(find.textContaining('PERMISSION_DENIED'), findsOneWidget);
    });

    testWidgets('取消选择不提示错误', (tester) async {
      final perm = _FakePermission(granted: true);
      final scanner = _ScriptedScanner(repo, permission: perm);
      final picker = _FakeFolderPicker(folderResult: null);
      await tester.pumpWidget(app(scanner: scanner, picker: picker));
      await tester.pumpAndSettle();
      // 首次进入空曲库时自动扫描成功 0 首的提示先展示并等其消失。
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加文件夹（推荐）'));
      await tester.pumpAndSettle();
      expect(picker.folderCalls, 1);
      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
