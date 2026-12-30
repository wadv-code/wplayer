import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/data/services/update_service.dart' show kDefaultUpdateProxyUrl;
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/settings_provider.dart';

import 'support/fake_player_service.dart';

/// 可编程的 SAF 选择器。
class _FakePicker implements FolderPicker {
  MediaFolderPick? folderResult;
  MediaFolderPick? filesResult;
  ScanChannelException? fling;

  /// tree URI -> 重扫结果；null / 缺省视为权限被撤销。
  final Map<String, MediaFolderPick?> persisted = {};
  final Set<String> throwOn = {};
  int folderCalls = 0;
  int fileCalls = 0;
  final List<String> persistedCalls = [];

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
    if (throwOn.contains(treeUri)) {
      throw const ScanChannelException('PROVIDER_ERROR');
    }
    return persisted[treeUri];
  }
}

/// MediaStore 扫描结果可脚本化的扫描器（其它行为沿用真实实现）。
class _ScriptedScanner extends LibraryScanner {
  _ScriptedScanner(super.repo);

  ScanResult result = const ScanSuccess(0);
  int scanCalls = 0;

  @override
  Future<ScanResult> scanWithResult() async {
    scanCalls++;
    return result;
  }
}

ScannedAudioEntry _entry(String path, {required String title}) => ScannedAudioEntry(
      path: path,
      title: title,
      artist: '歌手',
      album: '专辑',
      durationMs: 60000,
      trackNumber: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('外观设置：主题模式与强调色', () {
    test('AccentPreset 预置与解析', () {
      expect(AccentPreset.values.map((p) => p.label), ['青蓝', '霓裳紫', '珊瑚橙', '翡翠绿', '玫红']);
      expect(AccentPreset.parse('violet'), AccentPreset.violet);
      expect(AccentPreset.parse('rose'), AccentPreset.rose);
      expect(AccentPreset.parse(null), AccentPreset.cyan);
      expect(AccentPreset.parse('nope'), AccentPreset.cyan);
      expect(AccentPreset.values.map((p) => p.accent).toSet(), hasLength(5));
    });

    test('MemorySettingsStore 读写与注入初始值', () async {
      final store = MemorySettingsStore({'a': '1'});
      expect(await store.read('a'), '1');
      expect(await store.read('b'), isNull);
      await store.write('b', '2');
      expect(await store.read('b'), '2');
    });

    test('默认外观为深色 + 青蓝；从设置存储异步加载已保存外观', () async {
      final empty = ProviderContainer();
      addTearDown(empty.dispose);
      final initial = empty.read(appearanceProvider);
      expect(initial.themeMode, ThemeMode.dark);
      expect(initial.accent, AccentPreset.cyan);
      expect(empty.read(accentColorProvider), AccentPreset.cyan.accent);
      expect(empty.read(accentLightColorProvider), AccentPreset.cyan.accentLight);
      expect(empty.read(accentDimColorProvider), AccentPreset.cyan.accentDim);

      final container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(MemorySettingsStore({
            kSettingTheme: 'light',
            kSettingAccent: 'rose',
          })),
        ],
      );
      addTearDown(container.dispose);
      container.read(appearanceProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final state = container.read(appearanceProvider);
      expect(state.themeMode, ThemeMode.light);
      expect(state.accent, AccentPreset.rose);
      expect(container.read(accentColorProvider), AccentPreset.rose.accent);
      expect(container.read(accentLightColorProvider), AccentPreset.rose.accentLight);
      expect(container.read(accentDimColorProvider), AccentPreset.rose.accentDim);
    });

    test('setThemeMode / setAccent 立即生效并写入存储，新会话可恢复', () async {
      final store = MemorySettingsStore();
      final container = ProviderContainer(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      container.read(appearanceProvider);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final notifier = container.read(appearanceProvider.notifier);
      await notifier.setThemeMode(ThemeMode.system);
      expect(container.read(appearanceProvider).themeMode, ThemeMode.system);
      expect(store.values[kSettingTheme], 'system');

      await notifier.setAccent(AccentPreset.violet);
      expect(container.read(appearanceProvider).accent, AccentPreset.violet);
      expect(container.read(accentColorProvider), AccentPreset.violet.accent);
      expect(store.values[kSettingAccent], 'violet');

      // 用同一份存储新建会话：恢复上次选择。
      final restored = ProviderContainer(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
      );
      addTearDown(restored.dispose);
      restored.read(appearanceProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(restored.read(appearanceProvider).themeMode, ThemeMode.system);
      expect(restored.read(appearanceProvider).accent, AccentPreset.violet);
    });

    test('默认更新代理关闭，开关与地址写入存储并可恢复', () async {
      final store = MemorySettingsStore();
      final container = ProviderContainer(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      final initial = container.read(updateProxyProvider);
      expect(initial.enabled, isFalse);
      expect(initial.url, kDefaultUpdateProxyUrl);

      final notifier = container.read(updateProxyProvider.notifier);
      await notifier.setEnabled(true);
      await notifier.setUrl('https://proxy.example.com/');
      expect(store.values[kSettingUpdateProxyEnabled], 'true');
      expect(store.values[kSettingUpdateProxyUrl], 'https://proxy.example.com/');

      final restored = ProviderContainer(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
      );
      addTearDown(restored.dispose);
      restored.read(updateProxyProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(restored.read(updateProxyProvider).enabled, isTrue);
      expect(restored.read(updateProxyProvider).url, 'https://proxy.example.com/');
    });

    test('DbSettingsStore 读写数据库 app_settings 并跨会话恢复', () async {
      final db = AppDatabase(openInMemoryDatabase());
      addTearDown(db.close);
      final repo = LibraryRepository(db);
      final store = DbSettingsStore(repo.getSetting, repo.setSetting);
      await store.write('k', 'v');
      expect(await store.read('k'), 'v');

      final fake = FakePlayerService();
      final c1 = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          settingsStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(c1.dispose);
      c1.read(appearanceProvider);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await c1.read(appearanceProvider.notifier).setAccent(AccentPreset.emerald);
      await c1.read(appearanceProvider.notifier).setThemeMode(ThemeMode.light);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await repo.getSetting(kSettingAccent), 'emerald');
      expect(await repo.getSetting(kSettingTheme), 'light');

      final c2 = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          settingsStoreProvider.overrideWithValue(DbSettingsStore(repo.getSetting, repo.setSetting)),
        ],
      );
      addTearDown(c2.dispose);
      c2.read(appearanceProvider);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(c2.read(appearanceProvider).accent, AccentPreset.emerald);
      expect(c2.read(appearanceProvider).themeMode, ThemeMode.light);
    });
  });

  group('已授权 SAF 文件夹持久化与刷新重扫', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late FakePlayerService fake;
    late _FakePicker picker;
    late _ScriptedScanner scanner;
    late ProviderContainer container;

    setUp(() {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      fake = FakePlayerService();
      picker = _FakePicker();
      scanner = _ScriptedScanner(repo);
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          folderPickerProvider.overrideWithValue(picker),
          libraryScannerProvider.overrideWithValue(scanner),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('pickFolder 扫描入库，并把 SAF tree URI 保存到设置（savedFoldersProvider 可见）', () async {
      const uri = 'content://com.android.externalstorage.documents/tree/primary%3AMusic%2FMySongs';
      picker.folderResult = MediaFolderPick(
        uri: uri,
        entries: [
          _entry('/storage/emulated/0/Music/MySongs/a.mp3', title: 'A'),
          _entry('/storage/emulated/0/Music/MySongs/b.flac', title: 'B'),
        ],
      );

      final result = await container.read(libraryProvider.notifier).pickFolder();
      expect(result, isA<AddSongsSuccess>());
      expect((result as AddSongsSuccess).count, 2);
      expect(picker.folderCalls, 1);

      final tracks = await repo.allTracks();
      expect(tracks.map((t) => t.title).toSet(), {'A', 'B'});

      final folders = await repo.safFolders();
      expect(folders, hasLength(1));
      expect(folders.single.uri, uri);
      expect(folders.single.displayName, 'Music/MySongs');

      final visible = await container.read(savedFoldersProvider.future);
      expect(visible.map((f) => f.uri), [uri]);
    });

    test('pickFolder 取消不保存；通道失败返回带原因的 AddSongsFailure 且不保存', () async {
      final library = container.read(libraryProvider.notifier);

      picker.folderResult = null;
      expect(await library.pickFolder(), isA<AddSongsCanceled>());
      expect(await repo.safFolders(), isEmpty);

      picker.fling = const ScanChannelException('PERMISSION_DENIED');
      final failed = await library.pickFolder();
      expect(failed, isA<AddSongsFailure>());
      final message = (failed as AddSongsFailure).message;
      expect(message, contains('无法读取所选文件夹'));
      expect(message, contains('PERMISSION_DENIED'));
      expect(await repo.safFolders(), isEmpty);
      expect(await repo.allTracks(), isEmpty);
    });

    test('pickFiles 成功 / 取消 / 失败；文件选择不保存 SAF 目录', () async {
      final library = container.read(libraryProvider.notifier);

      picker.filesResult = const MediaFolderPick(entries: [
        ScannedAudioEntry(path: '/storage/emulated/0/Download/one.mp3', title: 'One', durationMs: 180000),
      ]);
      final ok = await library.pickFiles();
      expect(ok, isA<AddSongsSuccess>());
      expect((ok as AddSongsSuccess).count, 1);
      expect((await repo.allTracks()).single.title, 'One');
      expect(await repo.safFolders(), isEmpty);
      expect(picker.fileCalls, 1);

      picker.filesResult = null;
      expect(await library.pickFiles(), isA<AddSongsCanceled>());

      picker.fling = const ScanChannelException('NO_DOCUMENT');
      final failed = await library.pickFiles();
      expect(failed, isA<AddSongsFailure>());
      expect((failed as AddSongsFailure).message, contains('无法读取所选音频文件'));
      expect(failed.message, contains('NO_DOCUMENT'));
    });

    test('rescanSavedFolders 重扫已保存目录、跳过异常目录并移除权限被撤销的目录', () async {
      await repo.addSafFolder('uriA', displayName: 'A');
      await repo.addSafFolder('uriB', displayName: 'B');
      await repo.addSafFolder('uriC', displayName: 'C');
      picker.persisted['uriA'] = MediaFolderPick(
        uri: 'uriA',
        entries: [
          _entry('/m/a1.mp3', title: 'A1'),
          _entry('/m/a2.mp3', title: 'A2'),
        ],
      );
      picker.persisted['uriB'] = null; // 权限被撤销
      picker.throwOn.add('uriC'); // 提供方异常，不影响其它目录

      final total = await container.read(libraryProvider.notifier).rescanSavedFolders();
      expect(total, 2);
      expect(picker.persistedCalls.toSet(), {'uriA', 'uriB', 'uriC'});
      expect((await repo.allTracks()).map((t) => t.title).toSet(), {'A1', 'A2'});

      final remaining = (await repo.safFolders()).map((f) => f.uri).toSet();
      expect(remaining, {'uriA', 'uriC'});
      final visible = await container.read(savedFoldersProvider.future);
      expect(visible.map((f) => f.uri).toSet(), {'uriA', 'uriC'});
    });

    test('scanAll 合并 MediaStore + SAF 数量；MediaStore 失败时仍用 SAF 结果', () async {
      const uri = 'content://tree/primary%3AMusic';
      await repo.addSafFolder(uri, displayName: 'Music');
      picker.persisted[uri] = MediaFolderPick(
        uri: uri,
        entries: [_entry('/m/s1.mp3', title: 'S1')],
      );
      scanner.result = const ScanSuccess(3);

      final first = await container.read(libraryProvider.notifier).scanAll();
      expect(first, isA<ScanSuccess>());
      expect((first as ScanSuccess).count, 4);
      expect(scanner.scanCalls, 1);
      expect((await repo.allTracks()).map((t) => t.title), ['S1']);

      // MediaStore 无权限，但已保存 SAF 目录仍有新曲目：返回 ScanSuccess(SAF 数量)。
      scanner.result = const ScanFailure(ScanErrorKind.noPermission);
      picker.persisted[uri] = MediaFolderPick(
        uri: uri,
        entries: [
          _entry('/m/s2.mp3', title: 'S2'),
          _entry('/m/s3.mp3', title: 'S3'),
        ],
      );
      final second = await container.read(libraryProvider.notifier).scanAll();
      expect(second, isA<ScanSuccess>());
      expect((second as ScanSuccess).count, 2);
      expect((await repo.allTracks()).map((t) => t.title).toSet(), {'S1', 'S2', 'S3'});

      // SAF 权限也被撤销：返回 MediaStore 的失败结果，并清掉失效目录。
      picker.persisted[uri] = null;
      final third = await container.read(libraryProvider.notifier).scanAll();
      expect(third, isA<ScanFailure>());
      expect((third as ScanFailure).kind, ScanErrorKind.noPermission);
      expect(await repo.safFolders(), isEmpty);
      // 已入库曲目不因权限撤销被删除。
      expect(await repo.allTracks(), hasLength(3));
    });

    test('forgetSavedFolder 只移除保存项，不删除已入库曲目', () async {
      const uri = 'content://tree/primary%3ADownload';
      picker.folderResult = MediaFolderPick(
        uri: uri,
        entries: [_entry('/storage/emulated/0/Download/x.mp3', title: 'X')],
      );
      await container.read(libraryProvider.notifier).pickFolder();
      await container.read(savedFoldersProvider.future);
      expect((await repo.safFolders()), hasLength(1));

      await container.read(libraryProvider.notifier).forgetSavedFolder(uri);
      expect(await repo.safFolders(), isEmpty);
      expect(await container.read(savedFoldersProvider.future), isEmpty);
      expect((await repo.allTracks()).single.title, 'X');
    });
  });
}
