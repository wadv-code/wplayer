import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/audio/player_service.dart';

Track _track({String artworkKey = '', int durationMs = 120000}) => Track(
      id: 1,
      title: '夜空中最亮的星',
      artist: '逃跑计划',
      album: '世界',
      albumId: 7,
      durationMs: durationMs,
      path: 'content://media/external/audio/media/42',
      artworkKey: artworkKey,
      trackNumber: 3,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mediaItemForTrack（通知栏 / 系统媒体卡片元数据）', () {
    test('填充 title / artist / album / id / duration / extras', () {
      final item = mediaItemForTrack(
        _track(artworkKey: 'content://media/external/audio/albumart/3'),
        duration: const Duration(milliseconds: 234000),
        index: 2,
        queueLength: 10,
      );
      expect(item.id, 'content://media/external/audio/media/42');
      expect(item.title, '夜空中最亮的星');
      expect(item.artist, '逃跑计划');
      expect(item.album, '世界');
      expect(item.duration, const Duration(milliseconds: 234000));
      expect(item.artUri, Uri.parse('content://media/external/audio/albumart/3'));
      expect(item.extras, {'index': 2, 'queueLength': 10});
    });

    test('时长未知（<=0）置 null，交给系统按 PlaybackState 推算', () {
      final item = mediaItemForTrack(_track(durationMs: 0), duration: Duration.zero);
      expect(item.duration, isNull);
    });

    test('artUri：content:// / file:// 原样使用', () {
      expect(
        mediaItemForTrack(_track(artworkKey: 'content://com.android.providers/a'), duration: null)
            .artUri
            .toString(),
        'content://com.android.providers/a',
      );
      expect(
        mediaItemForTrack(_track(artworkKey: 'file:///storage/emulated/0/a.png'), duration: null)
            .artUri
            .toString(),
        'file:///storage/emulated/0/a.png',
      );
    });

    test('artUri：绝对路径映射为 file://', () {
      final item = mediaItemForTrack(_track(artworkKey: '/storage/emulated/0/Music/a.png'), duration: null);
      expect(item.artUri.toString(), 'file:///storage/emulated/0/Music/a.png');
    });

    test('artUri：无封面回退传入的 fallback（品牌 mark 缓存文件）', () {
      final fallback = Uri.file('/data/user/0/io.github.wadvcode.wplayer/cache/wplayer_mark_notification.png');
      final item = mediaItemForTrack(_track(), duration: null, fallbackArtUri: fallback);
      expect(item.artUri, fallback);
      // 未准备 fallback（如测试环境）时不设 artUri，由系统显示默认封面。
      expect(mediaItemForTrack(_track(), duration: null).artUri, isNull);
    });
  });

  group('通知小图标 / 启动页资源一致性（防 release 资源收缩回归）', () {
    final resDir = Directory('android/app/src/main/res');

    test('通知小图标是 drawable/ic_stat_wplayer.xml 矢量（白色单色）', () {
      final xml = File('${resDir.path}/drawable/ic_stat_wplayer.xml');
      expect(xml.existsSync(), isTrue, reason: '缺少 res/drawable/ic_stat_wplayer.xml');
      final content = xml.readAsStringSync();
      expect(content, contains('<vector'));
      expect(content, contains('android:width="24dp"'));
      expect(content, contains('android:viewportWidth="24"'));
      expect(content, contains('android:fillType="evenOdd"'));
      expect(content, contains('#FFFFFFFF'));
      // audio_service 配置引用的正是这个名字。
      final service = File('lib/services/audio/player_service.dart').readAsStringSync();
      expect(service, contains("'drawable/ic_stat_wplayer'"));
    });

    test('旧的 nodpi 通知 PNG 已删除（release 资源收缩曾丢它导致崩溃）', () {
      expect(
        File('${resDir.path}/drawable-nodpi/ic_stat_wplayer.png').existsSync(),
        isFalse,
      );
    });

    test('启动页 mark PNG 保留且被 launch_background 引用', () {
      final png = File('${resDir.path}/drawable-nodpi/wplayer_mark.png');
      expect(png.existsSync(), isTrue);
      for (final f in ['drawable/launch_background.xml', 'drawable-v21/launch_background.xml']) {
        final content = File('${resDir.path}/$f').readAsStringSync();
        expect(content, contains('@drawable/wplayer_mark'));
      }
    });

    test('兜底封面资源存在：assets/branding/wplayer_mark.png（通知栏用）', () {
      expect(
        File('assets/branding/wplayer_mark.png').existsSync(),
        isTrue,
        reason: '缺少 assets/branding/wplayer_mark.png',
      );
      final service = File('lib/services/audio/player_service.dart').readAsStringSync();
      expect(service, contains("kFallbackArtAsset = 'assets/branding/wplayer_mark.png'"));
    });

    test('启动图标 mipmap PNG 全密度保留', () {
      for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        expect(
          File('${resDir.path}/mipmap-$d/ic_launcher.png').existsSync(),
          isTrue,
          reason: '缺少 res/mipmap-$d/ic_launcher.png',
        );
      }
    });
  });

  group('播放状态同步（MediaSession actions）', () {
    test('源码包含 seek 系统动作与播放位置同步', () {
      final service = utf8.decode(File('lib/services/audio/player_service.dart').readAsBytesSync());
      expect(service, contains('MediaAction.seek'));
      expect(service, contains('updatePosition'));
      expect(service, contains('queueIndex'));
    });
  });
}
