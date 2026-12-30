import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/audio_file_scanner.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';

/// 测试用权限网关。
class _FakePermission implements PermissionGateway {
  _FakePermission({
    this.granted = false,
    this.grantOnRequest = true,
    this.permanentlyDenied = false,
  });

  bool granted;
  bool grantOnRequest;
  bool permanentlyDenied;
  bool settingsOpened = false;
  int requestCount = 0;

  @override
  Future<bool> isGranted() async => granted;

  @override
  Future<bool> request() async {
    requestCount++;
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

class _FakeChannel extends MethodChannel {
  _FakeChannel(this.handler) : super('fake/media_store');

  final Future<dynamic> Function(String method, dynamic args) handler;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async =>
      await handler(method, arguments) as T?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('扩展名过滤', () {
    test('支持的格式大小写不敏感', () {
      for (final name in [
        'a.mp3',
        'a.FLAC',
        'a.m4a',
        'a.aac',
        'a.ogg',
        'a.opus',
        'a.wav',
        'a.wma',
        'a.ape',
        '/storage/emulated/0/Music/周杰伦 - 夜曲.MP3',
      ]) {
        expect(isSupportedAudioFile(name), isTrue, reason: name);
      }
    });

    test('非音频与无扩展名被排除', () {
      for (final name in ['cover.jpg', 'a.mp4', 'a.txt', 'README', '.mp3', '/x/y.aiff', 'a.mp3.bak']) {
        expect(isSupportedAudioFile(name), isFalse, reason: name);
      }
    });

    test('audioExtensionOf 返回小写不带点的扩展名', () {
      expect(audioExtensionOf('/m/Song.M4A'), 'm4a');
      expect(audioExtensionOf('noext'), '');
    });
  });

  group('目录递归', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('wplayer_audio_scan_');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    void touch(String relative) {
      final f = File('${root.path}${Platform.pathSeparator}$relative');
      f.parent.createSync(recursive: true);
      f.writeAsStringSync('x');
    }

    test('递归查找嵌套目录中的音频并跳过非音频、隐藏目录', () {
      touch('a.mp3');
      touch('sub/b.flac');
      touch('sub/deep/c.ogg');
      touch('sub/deep/cover.jpg');
      touch('sub/readme.txt');
      touch('.hidden/secret.mp3');
      touch('.dotfile.mp3');
      touch('Android/data/com.tencent.mm/MicroMsg/Download/d.m4a');

      final files = listAudioFilesRecursive(root).map((f) => f.path).toList();
      final names = files.map((p) => p.split(Platform.pathSeparator).last).toSet();
      expect(names, {'a.mp3', 'b.flac', 'c.ogg', 'd.m4a'});
    });

    test('maxDepth 限制递归深度', () {
      touch('l1.mp3');
      touch('d1/l2.mp3');
      touch('d1/d2/l3.mp3');
      final names = listAudioFilesRecursive(root, maxDepth: 1)
          .map((f) => f.path.split(Platform.pathSeparator).last)
          .toSet();
      expect(names, {'l1.mp3', 'l2.mp3'});
    });

    test('真实目录扫描入库：标题取文件名回退，重复扫描按路径去重', () async {
      touch('sub/歌手 - 歌名.mp3');
      touch('sub/封面.jpg');
      final db = AppDatabase(openInMemoryDatabase());
      addTearDown(db.close);
      final repo = LibraryRepository(db);
      final scanner = LibraryScanner(repo, permission: _FakePermission());

      expect(await scanner.addLocalDirectory(root.path), 1);
      final tracks = await repo.allTracks();
      expect(tracks, hasLength(1));
      expect(tracks.single.title, '歌手 - 歌名');
      expect(tracks.single.artist, '未知艺术家');
      expect(tracks.single.album, '未知专辑');
      expect(tracks.single.path, endsWith('歌手 - 歌名.mp3'));

      expect(await scanner.addLocalDirectory(root.path), 1);
      expect(await repo.allTracks(), hasLength(1));
    });
  });

  group('元数据回退', () {
    test('损坏 / 非音频文件回退为标题 = 文件名、时长 0', () {
      final dir = Directory.systemTemp.createTempSync('wplayer_meta_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = File('${dir.path}${Platform.pathSeparator}我的歌曲.mp3')
        ..writeAsBytesSync(List<int>.generate(64, (i) => i % 7));
      final meta = readAudioFileMetadata(f);
      expect(meta.title, '我的歌曲');
      expect(meta.durationMs, 0);
      expect(meta.artist, isNull);
      expect(meta.album, isNull);
    });

    test('不存在的文件回退为文件名', () {
      final meta = readAudioFileMetadata(File('/no/such/Path - Missing.flac'));
      expect(meta.title, 'Path - Missing');
      expect(meta.durationMs, 0);
    });

    test('rowsFromFolderPick：空标题回退为文件名，空条目被跳过', () {
      final rows = LibraryScanner.rowsFromFolderPick(
        const MediaFolderPick(uri: 'content://tree/x', entries: [
          ScannedAudioEntry(
            path: '/storage/emulated/0/Download/QQ/夜曲.mp3',
            artist: '周杰伦',
            album: '十一月的萧邦',
            durationMs: 226000,
            trackNumber: 1,
          ),
          ScannedAudioEntry(path: '', title: 'bad'),
        ]),
        now: 99,
      );
      expect(rows, hasLength(1));
      final r = rows.single;
      expect(r.path.value, '/storage/emulated/0/Download/QQ/夜曲.mp3');
      expect(r.title.value, '夜曲');
      expect(r.artist.value, '周杰伦');
      expect(r.album.value, '十一月的萧邦');
      expect(r.durationMs.value, 226000);
      expect(r.artworkKey.value, '');
      expect(r.lastScannedAt.value, 99);
    });

    test('原生 SAF 条目为 content:// URI 时同样入库（标题回退文件名，不认作真实路径）', () async {
      final db = AppDatabase(openInMemoryDatabase());
      addTearDown(db.close);
      final repo = LibraryRepository(db);
      const uri =
          'content://com.android.externalstorage.documents/tree/primary%3AMusic/document/primary%3AMusic%2Fdemo%2F%E5%A4%9C%E6%9B%B2.mp3';
      final rows = LibraryScanner.rowsFromFolderPick(
        const MediaFolderPick(entries: [ScannedAudioEntry(path: uri)]),
      );
      expect(rows.single.path.value, uri);
      expect(rows.single.title.value, isNotEmpty);
      expect(rows.single.title.value, isNot('未知曲目'));
      expect(await repo.upsertTracks(rows), 1);
      // 再次写入同一 URI 不产生重复。
      expect(await repo.upsertTracks(rows), 1);
      expect(await repo.allTracks(), hasLength(1));
    });

    test('SAF 返回的条目与真实路径目录扫描都能读入元数据（content URI 也能入库）', () async {
      final dir = Directory.systemTemp.createTempSync('wplayer_meta2_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final mp3 = File('${dir.path}${Platform.pathSeparator}夜间巴士.mp3')
        ..writeAsBytesSync(List<int>.generate(32, (i) => i));
      final flac = File('${dir.path}${Platform.pathSeparator}next.flac')
        ..writeAsBytesSync(List<int>.generate(32, (i) => i));
      final db = AppDatabase(openInMemoryDatabase());
      addTearDown(db.close);
      final repo = LibraryRepository(db);
      final scanner = LibraryScanner(repo, permission: _FakePermission());

      expect(await scanner.addLocalFiles([mp3.path, flac.path, '${dir.path}${Platform.pathSeparator}x.jpg']), 2);
      final tracks = await repo.allTracks();
      expect(tracks.map((t) => t.title).toSet(), {'夜间巴士', 'next'});
      expect(tracks.map((t) => t.path).toSet(), {mp3.path, flac.path});
    });

    test('rowsFromSongs：未提供回退函数时仍是“未知曲目”，提供后用文件名', () {
      const song = MediaSong(title: '  ', data: '/m/无名.mp3');
      expect(LibraryScanner.rowsFromSongs([song]).single.title.value, '未知曲目');
      final withFallback = LibraryScanner.rowsFromSongs(
        [song],
        fallbackTitle: (s) => fileNameWithoutExtension(s.data ?? ''),
      );
      expect(withFallback.single.title.value, '无名');
    });
  });

  group('扫描错误分类', () {
    late AppDatabase db;
    late LibraryRepository repo;

    setUp(() {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
    });

    tearDown(() => db.close());

    test('用户拒绝权限 → noPermission，不查询媒体库', () async {
      final calls = <String>[];
      final perm = _FakePermission(granted: false, grantOnRequest: false);
      final scanner = LibraryScanner(
        repo,
        permission: perm,
        library: MediaLibrary(
          channel: _FakeChannel((method, _) async {
            calls.add(method);
            return <dynamic>[];
          }),
        ),
      );
      final result = await scanner.scanWithResult();
      expect(result, isA<ScanFailure>());
      final f = result as ScanFailure;
      expect(f.kind, ScanErrorKind.noPermission);
      expect(f.reason, contains('权限'));
      expect(perm.requestCount, 1);
      expect(calls, isEmpty);
    });

    test('权限被永久拒绝 → permissionPermanentlyDenied', () async {
      final perm = _FakePermission(granted: false, grantOnRequest: false, permanentlyDenied: true);
      final scanner = LibraryScanner(repo, permission: perm);
      final result = await scanner.scanWithResult();
      expect((result as ScanFailure).kind, ScanErrorKind.permissionPermanentlyDenied);
      expect(result.reason, contains('设置'));
      expect(await perm.openAppSettings(), isTrue);
      expect(perm.settingsOpened, isTrue);
    });

    test('通道未注册（MissingPluginException）→ channelError', () async {
      final perm = _FakePermission(granted: true);
      final scanner = LibraryScanner(
        repo,
        permission: perm,
        library: MediaLibrary(
          channel: _FakeChannel((method, _) async {
            throw MissingPluginException('no impl');
          }),
        ),
      );
      final result = await scanner.scanWithResult();
      expect((result as ScanFailure).kind, ScanErrorKind.channelError);
      expect(result.reason, contains('通道异常'));
    });

    test('原生返回 PlatformException → channelError 且带原因', () async {
      final perm = _FakePermission(granted: true);
      final scanner = LibraryScanner(
        repo,
        permission: perm,
        library: MediaLibrary(
          channel: _FakeChannel((method, _) async {
            throw PlatformException(code: 'MEDIA_STORE_ERROR', message: 'cursor failed');
          }),
        ),
      );
      final result = await scanner.scanWithResult();
      final f = result as ScanFailure;
      expect(f.kind, ScanErrorKind.channelError);
      expect(f.reason, contains('MEDIA_STORE_ERROR'));
    });

    test('权限通过且无歌曲 → ScanSuccess(0)', () async {
      final perm = _FakePermission(granted: true);
      final scanner = LibraryScanner(
        repo,
        permission: perm,
        library: MediaLibrary(
          channel: _FakeChannel((method, _) async => const <dynamic>[]),
        ),
      );
      final result = await scanner.scanWithResult();
      expect(result, isA<ScanSuccess>());
      expect(result.musicCount, 0);
    });

    test('权限请求阶段抛异常 → channelError', () async {
      final scanner = LibraryScanner(repo, permission: _ThrowingPermission());
      final result = await scanner.scanWithResult();
      expect((result as ScanFailure).kind, ScanErrorKind.channelError);
    });

    test('SAF 通道失败映射为 ScanChannelException；取消返回 null', () async {
      final perm = _FakePermission(granted: true);
      final failing = LibraryScanner(
        repo,
        permission: perm,
        folderChannel: _FakeChannel((method, _) async {
          throw PlatformException(code: 'SECURITY_EXCEPTION', message: 'no grant');
        }),
      );
      await expectLater(failing.pickFolderWithNative(), throwsA(isA<ScanChannelException>()));
      await expectLater(failing.pickFilesWithNative(), throwsA(isA<ScanChannelException>()));

      final canceled = LibraryScanner(
        repo,
        permission: perm,
        folderChannel: _FakeChannel((method, _) async => null),
      );
      expect(await canceled.pickFolderWithNative(), isNull);
      expect(await canceled.pickFilesWithNative(), isNull);
    });

    test('SAF：目录选择与多选文件各走一次通道，结果写入曲库', () async {
      final methods = <String>[];
      final perm = _FakePermission(granted: true);
      final scanner = LibraryScanner(
        repo,
        permission: perm,
        folderChannel: _FakeChannel((method, _) async {
          methods.add(method);
          if (method == 'pickAndScanTree') {
            return {
              'uri': 'content://com.android.externalstorage.documents/tree/primary%3AMusic',
              'entries': [
                {'path': '/storage/emulated/0/Music/a.mp3', 'title': 'A', 'duration': 180000},
              ],
            };
          }
          return {
            'uri': null,
            'entries': [
              {'path': 'content://doc/1', 'title': '', 'duration': 180000},
              {'path': '', 'title': 'skip'},
            ],
          };
        }),
      );
      final folder = await scanner.pickFolderWithNative();
      expect(folder, isNotNull);
      expect(await scanner.addFolderPick(folder!), 1);
      final files = await scanner.pickFilesWithNative();
      expect(files!.entries, hasLength(2));
      expect(await scanner.addFolderPick(files), 1);
      expect(methods, ['pickAndScanTree', 'pickAudioDocuments']);
      final tracks = await repo.allTracks();
      expect(tracks.map((t) => t.title).toSet(), {'A', '1'});
    });
  });
}

class _ThrowingPermission implements PermissionGateway {
  @override
  Future<bool> isGranted() async => throw StateError('boom');

  @override
  Future<bool> request() async => throw StateError('boom');

  @override
  Future<bool> isPermanentlyDenied() async => false;

  @override
  Future<bool> openAppSettings() async => false;
}
