import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:wplayer/domain/models/lyrics.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/lyrics_provider.dart';
import 'package:wplayer/state/player_provider.dart';

import 'support/fake_player_service.dart';

/// 假歌词加载器：按路径返回预置结果（避免在 widget 测试里读真实文件 / isolate）。
class _FakeLyricsLoader extends LyricsLoader {
  _FakeLyricsLoader(this.byPath);

  final Map<String, LyricsResult> byPath;
  int calls = 0;

  @override
  Future<LyricsResult> load({required String path, String? embeddedLyrics}) async {
    calls++;
    return byPath[path] ?? LyricsResult.empty;
  }
}

Track _track(int i, String path) => Track(
      id: 0,
      title: 'Song $i',
      artist: 'Artist $i',
      album: 'Album $i',
      albumId: i,
      durationMs: 60000,
      path: path,
      artworkKey: '',
      trackNumber: i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseLrc', () {
    test('多时间戳、1~3 位毫秒、冒号毫秒、整秒、offset 与元数据', () {
      const raw = '''
[ti:夜曲]
[ar:周杰伦]
[al:十一月的萧邦]
[by:tester]
[offset:500]
[00:00.00]前奏
[00:12.34][01:02.50]第一句
[00:20.5]半秒
[00:30]整秒
[00:40:123]冒号毫秒
[00:50.123]三毫秒
''';
      final parsed = parseLrc(raw);
      expect(parsed.meta['ti'], '夜曲');
      expect(parsed.meta['ar'], '周杰伦');
      expect(parsed.meta['al'], '十一月的萧邦');
      expect(parsed.meta['by'], 'tester');
      expect(parsed.meta.containsKey('offset'), isFalse);
      expect(parsed.lines.map((l) => l.timeMs).toList(), [
        0,
        11840,
        20000,
        29500,
        39623,
        49623,
        62000,
      ]);
      expect(parsed.lines.first, const LyricLine(0, '前奏'));
      expect(parsed.lines[1], const LyricLine(11840, '第一句'));
      expect(parsed.lines[6], const LyricLine(62000, '第一句'));
      expect(parsed.lines.where((l) => l.text == '半秒').single.timeMs, 20000);
      expect(parsed.lines.where((l) => l.text == '整秒').single.timeMs, 29500);
      expect(parsed.lines.where((l) => l.text == '冒号毫秒').single.timeMs, 39623);
      expect(parsed.lines.where((l) => l.text == '三毫秒').single.timeMs, 49623);
      expect(parsed.isEmpty, isFalse);
    });

    test('负 offset 让歌词延后；时间不会小于 0', () {
      final parsed = parseLrc('[offset:-250]\n[00:01.00]A\n[00:00.01]B');
      expect(parsed.lines.map((l) => l.timeMs).toList(), [260, 1250]);
      expect(parsed.lines.first, const LyricLine(260, 'B'));
      expect(parsed.meta.containsKey('offset'), isFalse);

      final clamped = parseLrc('[offset:5000]\n[00:01.00]A');
      expect(clamped.lines.single.timeMs, 0);
    });

    test('BOM / CRLF / 乱序 / 空文本占位行', () {
      final parsed = parseLrc('\uFEFF[00:10.00]后\n[00:02.00]前\r\n[00:05.00]\r\n');
      expect(parsed.lines, const [
        LyricLine(2000, '前'),
        LyricLine(5000, ''),
        LyricLine(10000, '后'),
      ]);
    });

    test('纯文本 / 空内容没有时间轴', () {
      expect(parseLrc('').isEmpty, isTrue);
      expect(parseLrc('只是一段没有时间戳的歌词\n第二行').isEmpty, isTrue);
      expect(parseLrc('   \n\n').isEmpty, isTrue);
    });
  });

  group('currentLyricIndex', () {
    const lines = [
      LyricLine(1000, 'a'),
      LyricLine(3000, 'b'),
      LyricLine(5000, 'c'),
    ];

    test('边界与区间', () {
      expect(currentLyricIndex(lines, Duration.zero), -1);
      expect(currentLyricIndex(lines, const Duration(milliseconds: 999)), -1);
      expect(currentLyricIndex(lines, const Duration(milliseconds: 1000)), 0);
      expect(currentLyricIndex(lines, const Duration(milliseconds: 2999)), 0);
      expect(currentLyricIndex(lines, const Duration(milliseconds: 3000)), 1);
      expect(currentLyricIndex(lines, const Duration(milliseconds: 4999)), 1);
      expect(currentLyricIndex(lines, const Duration(milliseconds: 5000)), 2);
      expect(currentLyricIndex(lines, const Duration(hours: 1)), 2);
    });

    test('空列表返回 -1；首行 0ms 在起播时即高亮', () {
      expect(currentLyricIndex(const [], const Duration(seconds: 1)), -1);
      expect(currentLyricIndex(const [LyricLine(0, 'start')], Duration.zero), 0);
    });
  });

  group('LyricsLoader', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('wplayer_lyrics_');
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    File writeFile(String name, String content) {
      final f = File(p.join(dir.path, name));
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(content);
      return f;
    }

    test('优先加载同目录同名 .lrc（大小写不敏感），且优先于内嵌歌词', () async {
      final audio = writeFile('track.mp3', 'not really audio');
      writeFile('TRACK.LRC', '[00:01.00]本地歌词\n[00:03.50]第二句');

      final result = await const LyricsLoader().load(
        path: audio.path,
        embeddedLyrics: '[00:02.00]内嵌歌词',
      );
      expect(result.source, LyricsSource.lrcFile);
      expect(result.hasLyrics, isTrue);
      expect(result.lyrics.lines, const [
        LyricLine(1000, '本地歌词'),
        LyricLine(3500, '第二句'),
      ]);
    });

    test('没有 .lrc 时使用内嵌歌词（参数传入，不依赖真实音频文件）', () async {
      final path = p.join(dir.path, 'embedded_only.mp3');
      final result = await const LyricsLoader().load(
        path: path,
        embeddedLyrics: '[00:02.00]内嵌歌词',
      );
      expect(result.source, LyricsSource.embedded);
      expect(result.hasLyrics, isTrue);
      expect(result.lyrics.lines.single, const LyricLine(2000, '内嵌歌词'));
    });

    test('同名 .lrc 解析不出时间轴时回退内嵌歌词', () async {
      final audio = writeFile('bad.mp3', 'x');
      writeFile('bad.lrc', '没有时间戳的纯文本');
      final result = await const LyricsLoader().load(
        path: audio.path,
        embeddedLyrics: '[00:04.00]回退成功',
      );
      expect(result.source, LyricsSource.embedded);
      expect(result.lyrics.lines.single.text, '回退成功');
    });

    test('没有歌词 / content:// / http / 空内嵌 → 空结果', () async {
      final missing = p.join(dir.path, 'nothing.mp3');
      expect((await const LyricsLoader().load(path: missing)).hasLyrics, isFalse);
      expect((await const LyricsLoader().load(path: missing)).source, LyricsSource.none);

      final content = await const LyricsLoader().load(path: 'content://media/external/audio/1');
      expect(content.hasLyrics, isFalse);
      expect(content.source, LyricsSource.none);

      final plainAudio = writeFile('plain.mp3', 'x');
      final plain = await const LyricsLoader().load(path: plainAudio.path, embeddedLyrics: '纯文本');
      expect(plain.hasLyrics, isFalse);
    });
  });

  group('lyricsProvider / currentLyricIndexProvider', () {
    late AppDatabase db;
    late FakePlayerService fake;
    late _FakeLyricsLoader loader;
    late ProviderContainer container;
    late List<Track> tracks;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      fake = FakePlayerService();
      await LibraryScanner(LibraryRepository(db)).mergeTracks([
        _track(1, '/music/with_lyrics.mp3'),
        _track(2, '/music/no_lyrics.mp3'),
      ]);
      loader = _FakeLyricsLoader({
        '/music/with_lyrics.mp3': LyricsResult(
          source: LyricsSource.embedded,
          lyrics: parseLrc('[00:00.00]第一行\n[00:05.00]第二行\n[00:10.00]第三行'),
        ),
      });
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          lyricsLoaderProvider.overrideWithValue(loader),
        ],
      );
      tracks = await container.read(libraryProvider.future);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('按当前曲目加载歌词并随进度计算高亮行', () async {
      final sub = container.listen(currentLyricIndexProvider, (_, _) {});
      addTearDown(sub.close);

      final player = container.read(playerProvider.notifier);
      await player.playQueue(tracks, 0);
      final result = await container.read(currentLyricsProvider.future);
      expect(result.hasLyrics, isTrue);
      expect(result.source, LyricsSource.embedded);
      expect(container.read(currentLyricIndexProvider), 0);

      fake.positionCtrl.add(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(container.read(currentLyricIndexProvider), 1);

      fake.positionCtrl.add(const Duration(seconds: 11));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(container.read(currentLyricIndexProvider), 2);

      // 切到没有歌词的曲目：空结果，索引 -1。
      await player.playQueue(tracks, 1);
      final none = await container.read(currentLyricsProvider.future);
      expect(none.hasLyrics, isFalse);
      expect(container.read(currentLyricIndexProvider), -1);
    });
  });
}
