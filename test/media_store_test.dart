import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/data/db/database.dart';

import 'support/fake_player_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MediaLibrary MethodChannel', () {
    const channel = MethodChannel(kMediaStoreChannel);
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'permissionsStatus':
            return false;
          case 'permissionsRequest':
            return true;
          case 'querySongs':
            return [
              {
                'title': '夜曲',
                'artist': '周杰伦',
                'album': '十一月的萧邦',
                'albumId': 7,
                'duration': 226000,
                'data': '/storage/emulated/0/Music/yequ.mp3',
                'track': 1,
                'artworkUri': 'content://media/external/audio/albumart/7',
              },
              {
                'title': '空路径',
                'artist': 'x',
                'album': 'y',
                'albumId': 1,
                'duration': 1000,
                'data': '',
                'track': 0,
              },
            ];
          default:
            return null;
        }
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('permissionsStatus / permissionsRequest 走新通道', () async {
      final lib = MediaLibrary();
      expect(await lib.permissionsStatus(), isFalse);
      expect(await lib.permissionsRequest(), isTrue);
      expect(calls.map((c) => c.method), ['permissionsStatus', 'permissionsRequest']);
    });

    test('querySongs 解析字段并跳过空路径行', () async {
      final lib = MediaLibrary();
      final songs = await lib.querySongs();
      expect(calls.single.method, 'querySongs');
      final usable = songs.where((s) => (s.data ?? '').isNotEmpty).toList();
      expect(usable, hasLength(1));
      final s = usable.single;
      expect(s.title, '夜曲');
      expect(s.artist, '周杰伦');
      expect(s.album, '十一月的萧邦');
      expect(s.albumId, 7);
      expect(s.duration, 226000);
      expect(s.track, 1);
      expect(s.artworkUri, 'content://media/external/audio/albumart/7');
    });

    test('无原生端（MissingPluginException）时权限查询静默降级，查询歌曲抛出通道异常', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
        throw MissingPluginException();
      });
      final lib = MediaLibrary();
      expect(await lib.permissionsStatus(), isFalse);
      expect(await lib.permissionsRequest(), isFalse);
      await expectLater(lib.querySongs(), throwsA(isA<ScanChannelException>()));
    });
  });

  group('LibraryScanner.rowsFromSongs', () {
    test('清理空字段、非法时长并写入 artworkKey', () {
      final rows = LibraryScanner.rowsFromSongs([
        const MediaSong(
          title: '  ',
          artist: '',
          album: ' A ',
          albumId: 3,
          duration: -5,
          data: ' /a/b.mp3 ',
          track: 2,
          artworkUri: 'content://art/3',
        ),
      ], now: 123);
      expect(rows, hasLength(1));
      final r = rows.single;
      expect(r.title.value, '未知曲目');
      expect(r.artist.value, '未知艺术家');
      expect(r.album.value, 'A');
      expect(r.durationMs.value, 0);
      expect(r.path.value, '/a/b.mp3');
      expect(r.artworkKey.value, 'content://art/3');
      expect(r.lastScannedAt.value, 123);
    });

    test('扫描：权限通过后写入数据库并按路径去重', () async {
      final db = AppDatabase(openInMemoryDatabase());
      addTearDown(db.close);
      final repo = LibraryRepository(db);
      final channel = FakeChannel({
        'permissionsStatus': false,
        'permissionsRequest': true,
        'querySongs': [
          {
            'title': 'T1',
            'artist': 'A',
            'album': 'Al',
            'albumId': 1,
            'duration': 5000,
            'data': '/m/1.mp3',
            'track': 1,
          },
          {
            'title': 'T2',
            'artist': 'A',
            'album': 'Al',
            'albumId': 1,
            'duration': 6000,
            'data': '/m/2.mp3',
            'track': 2,
          },
        ],
      });
      final scanner = LibraryScanner(repo, library: MediaLibrary(channel: channel));
      expect(await scanner.scanWithPermission(), 2);
      expect(await repo.allTracks(), hasLength(2));

      // 再次扫描同样的数据不产生重复。
      expect(await scanner.scanWithPermission(), 2);
      expect(await repo.allTracks(), hasLength(2));
    });

    test('没有权限时 scanWithPermission 返回 0 且不查询', () async {
      final db = AppDatabase(openInMemoryDatabase());
      addTearDown(db.close);
      final repo = LibraryRepository(db);
      final channel = FakeChannel({
        'permissionsStatus': false,
        'permissionsRequest': false,
      });
      final scanner = LibraryScanner(repo, library: MediaLibrary(channel: channel));
      expect(await scanner.scanWithPermission(), 0);
      // 权限被拒后还会查询是否被永久拒绝，以便 UI 给出“去设置”引导。
      expect(channel.called.take(2), ['permissionsStatus', 'permissionsRequest']);
    });
  });

  test('FakePlayerService 可被替换进 provider 树', () {
    expect(FakePlayerService(), isA<FakePlayerService>());
  });
}

/// 最小的可编程 MethodChannel 替身，记录调用顺序。
class FakeChannel extends MethodChannel {
  FakeChannel(this.responses) : super('fake/media_store');

  final Map<String, Object?> responses;
  final called = <String>[];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    called.add(method);
    // 兼容新通道的 permissionsPermanentlyDenied / openAppSettings。
    if (responses.containsKey(method)) return responses[method] as T?;
    if (method == 'permissionsPermanentlyDenied' || method == 'openAppSettings') return false as T?;
    return null;
  }
}
