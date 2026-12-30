import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/audio_file_scanner.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/search_provider.dart';
import 'package:wplayer/ui/pages/home_page.dart';

import 'support/fake_player_service.dart';

Track _fullTrack({
  int id = 0,
  String title = 'Song 1',
  String artist = 'Singer A',
  String album = 'Record',
  int albumId = 1,
  String path = '/music/song1.flac',
  String artworkKey = '',
  int trackNumber = 1,
  int trackTotal = 2,
  String albumArtist = 'Band X',
  String genre = 'Rock / Indie',
  int year = 2005,
  int discNumber = 1,
  String composer = 'Composer C',
  int bitrate = 900000,
  int sampleRate = 44100,
  String lyrics = 'line1\nline2',
  String comment = 'note',
}) =>
    Track(
      id: id,
      title: title,
      artist: artist,
      album: album,
      albumId: albumId,
      durationMs: 180000,
      path: path,
      artworkKey: artworkKey,
      trackNumber: trackNumber,
      trackTotal: trackTotal,
      albumArtist: albumArtist,
      genre: genre,
      year: year,
      discNumber: discNumber,
      composer: composer,
      bitrate: bitrate,
      sampleRate: sampleRate,
      lyrics: lyrics,
      comment: comment,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Track 元信息 getter 与格式化', () {
    test('副标题：歌手 · 专辑；未知专辑只展示歌手', () {
      expect(_fullTrack().subtitle, 'Singer A · Record');
      expect(_fullTrack(album: kUnknownAlbum).subtitle, 'Singer A');
      expect(_fullTrack(album: '').subtitle, 'Singer A');
      expect(_fullTrack(artist: '', album: 'Record').subtitle, 'Record');
    });

    test('扩展名解析（大小写 / 本地路径 / SAF 百分号编码 URI）', () {
      expect(_fullTrack(path: '/music/song1.FLAC').extension, 'flac');
      expect(
        _fullTrack(
          path: 'content://com.android.externalstorage.documents/document/primary%3AMusic%2Fsong.mp3',
        ).extension,
        'mp3',
      );
      expect(_fullTrack(path: '/music/noext').extension, '');
    });

    test('专辑歌手缺省回退到曲目歌手', () {
      expect(_fullTrack().effectiveAlbumArtist, 'Band X');
      expect(_fullTrack(albumArtist: '').effectiveAlbumArtist, 'Singer A');
      expect(_fullTrack(albumArtist: '  ').effectiveAlbumArtist, 'Singer A');
    });

    test('采样率 / 比特率 / 音质摘要格式化', () {
      expect(_fullTrack(sampleRate: 44100).sampleRateLabel, '44.1 kHz');
      expect(_fullTrack(sampleRate: 48000).sampleRateLabel, '48 kHz');
      expect(_fullTrack(sampleRate: 96000).sampleRateLabel, '96 kHz');
      expect(_fullTrack(sampleRate: 0).sampleRateLabel, '');
      expect(_fullTrack(bitrate: 320000).bitrateLabel, '320 kbps');
      expect(_fullTrack(bitrate: 900000).bitrateLabel, '900 kbps');
      expect(_fullTrack(bitrate: 0).bitrateLabel, '');
      expect(_fullTrack().qualitySummary, 'FLAC · 900 kbps · 44.1 kHz');
      expect(
        _fullTrack(path: '/music/a.mp3', bitrate: 0, sampleRate: 0).qualitySummary,
        'MP3',
      );
      expect(
        _fullTrack(path: '/music/noext', bitrate: 0, sampleRate: 0).qualitySummary,
        '',
      );
    });

    test('歌词存在性判断', () {
      expect(_fullTrack().hasLyrics, isTrue);
      expect(_fullTrack(lyrics: '  ').hasLyrics, isFalse);
    });
  });

  group('曲目号 / 总数与稳定哈希', () {
    test('decodeTrackNumbers 兼容 3/12、MediaStore 1000 编码与缺省', () {
      expect(decodeTrackNumbers(3, 12), (track: 3, total: 12));
      expect(decodeTrackNumbers(1002, 0), (track: 1, total: 2));
      expect(decodeTrackNumbers(3, 0), (track: 3, total: 0));
      expect(decodeTrackNumbers(null, null), (track: 0, total: 0));
      expect(decodeTrackNumbers(-1, -2), (track: 0, total: 0));
    });

    test('stableAlbumId 对专辑名 + 专辑歌手稳定，未知专辑为 0', () {
      expect(stableAlbumId('', albumArtist: 'A'), 0);
      final a = stableAlbumId('Record', albumArtist: 'Band X');
      expect(a, greaterThan(0));
      expect(stableAlbumId('Record', albumArtist: 'Band X'), a);
      expect(stableAlbumId('Record', albumArtist: 'Band Y'), isNot(a));
      expect(stableAlbumId('Record'), isNot(0));
    });

    test('saveArtworkFile 按来源键稳定命名并识别 PNG/JPEG/WebP', () {
      final dir = Directory.systemTemp.createTempSync('wplayer_art_');
      addTearDown(() => dir.deleteSync(recursive: true));
      const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0];
      const jpg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
      final path = saveArtworkFile(
        directory: dir.path,
        sourceKey: '/music/a.mp3',
        bytes: Uint8List.fromList(png),
        mimeType: 'image/jpeg', // MIME 优先于内容探测
      );
      expect(path, isNot(''));
      expect(File(path).existsSync(), isTrue);
      expect(p.extension(path), '.jpg');
      expect(
        saveArtworkFile(
          directory: dir.path,
          sourceKey: '/music/a.mp3',
          bytes: Uint8List.fromList(png),
          mimeType: 'image/jpeg',
        ),
        path,
      );
      expect(
        saveArtworkFile(
          directory: dir.path,
          sourceKey: '/music/b.flac',
          bytes: Uint8List.fromList(png),
        ),
        endsWith('.png'),
      );
      expect(
        saveArtworkFile(
          directory: dir.path,
          sourceKey: '/music/c.mp3',
          bytes: Uint8List.fromList(jpg),
          mimeType: 'image/jpeg',
        ),
        endsWith('.jpg'),
      );
      expect(
        saveArtworkFile(
          directory: dir.path,
          sourceKey: '/music/empty.mp3',
          bytes: Uint8List(0),
        ),
        '',
      );
    });
  });

  group('真实标签解析（手工构造 ID3v2.3 MP3 样本）', () {
    List<int> buildTaggedMp3() {
      List<int> be32(int v) => [(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff];
      List<int> frame(String id, List<int> data) =>
          [...id.codeUnits, ...be32(data.length), 0, 0, ...data];
      List<int> text(String s) => [3, ...utf8.encode(s)];
      // 1x1 PNG
      const png = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44,
        0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F,
        0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60,
        0x00, 0x00, 0x00, 0x02, 0x00, 0x01, 0xE2, 0x21, 0xBC, 0x33, 0x00, 0x00, 0x00, 0x00, 0x49,
        0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
      ];
      final pngBytes = Uint8List.fromList(png);
      final frames = <int>[
        ...frame('TIT2', text('Real Song')),
        ...frame('TPE1', text('Lead Artist')),
        ...frame('TPE2', text('Album Artist')),
        ...frame('TALB', text('Real Album')),
        ...frame('TCON', text('Rock')),
        ...frame('TYER', text('2005')),
        ...frame('TRCK', text('3/12')),
        ...frame('TPOS', text('2/2')),
        ...frame('TCOM', text('Composer C')),
        ...frame('USLT', [3, ...ascii.encode('eng'), 0, ...utf8.encode('[00:01.00]hello')]),
        ...frame('APIC', [0, ...utf8.encode('image/png'), 0, 3, 0, ...pngBytes]),
      ];
      final n = frames.length;
      final tag = [
        0x49, 0x44, 0x33, 3, 0, 0, // ID3 v2.3
        (n >> 21) & 0x7f, (n >> 14) & 0x7f, (n >> 7) & 0x7f, n & 0x7f,
        ...frames,
      ];
      // MPEG1 Layer III 128kbps 44.1kHz stereo：帧长 417 字节，重复 40 帧。
      final mpeg = <int>[];
      for (var i = 0; i < 40; i++) {
        final f = List<int>.filled(417, 0);
        f.setRange(0, 4, [0xff, 0xfb, 0x92, 0x64]);
        mpeg.addAll(f);
      }
      return [...tag, ...mpeg];
    }

    test('readAudioFileMetadata 解析 MP3 完整标签与内嵌封面', () {
      final dir = Directory.systemTemp.createTempSync('wplayer_mp3_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'tagged.mp3'))..writeAsBytesSync(buildTaggedMp3());

      final meta = readAudioFileMetadata(file, fallbackTitle: '不应使用的回退标题');
      expect(meta.title, 'Real Song');
      // MP3 的 TPE1 是曲目歌手，TPE2 是专辑歌手（库内 AudioMetadata 的顺序不可靠，已纠正）。
      expect(meta.artist, 'Lead Artist');
      expect(meta.albumArtist, 'Album Artist');
      expect(meta.album, 'Real Album');
      expect(meta.genre, 'Rock');
      expect(meta.year, 2005);
      expect(meta.trackNumber, 3);
      expect(meta.trackTotal, 12);
      expect(meta.discNumber, 2);
      expect(meta.composer, 'Composer C');
      expect(meta.bitrate, 128000);
      expect(meta.sampleRate, 44100);
      expect(meta.durationMs, greaterThan(0));
      expect(meta.lyrics, contains('hello'));
      expect(meta.hasArtwork, isTrue);
      expect(meta.artworkMimeType, 'image/png');

      final rows = rowsFromLocalPaths([file.path], 9, artworkDir: dir.path);
      final row = rows.single;
      expect(row.title.value, 'Real Song');
      expect(row.artist.value, 'Lead Artist');
      expect(row.albumArtist.value, 'Album Artist');
      expect(row.albumId.value, stableAlbumId('Real Album', albumArtist: 'Album Artist'));
      expect(row.genre.value, 'Rock');
      expect(row.year.value, 2005);
      expect(row.trackNumber.value, 3);
      expect(row.trackTotal.value, 12);
      expect(row.discNumber.value, 2);
      expect(row.composer.value, 'Composer C');
      expect(row.bitrate.value, 128000);
      expect(row.sampleRate.value, 44100);
      expect(row.lyrics.value, contains('hello'));
      final artPath = row.artworkKey.value;
      expect(artPath, endsWith('.png'));
      expect(File(artPath).existsSync(), isTrue);
      expect(File(artPath).lengthSync(), greaterThan(0));
    });
  });

  group('扫描行构建：新元信息字段', () {
    test('rowsFromSongs 映射全部标签，派生安全 albumId，保留显式 albumId', () {
      final rows = LibraryScanner.rowsFromSongs(
        [
          MediaSong(
            title: 'Song 1',
            artist: 'Singer A',
            album: 'Record',
            albumArtist: 'Band X',
            duration: 180000,
            data: '/music/song1.flac',
            track: 3,
            trackTotal: 12,
            artworkUri: '/cache/art/1.jpg',
            genre: 'Rock',
            year: 2005,
            discNumber: 2,
            composer: 'Composer C',
            bitrate: 900000,
            sampleRate: 96000,
            lyrics: 'line1',
            comment: 'note',
          ),
          MediaSong(
            title: 'Song 2',
            artist: 'Singer B',
            album: 'Record',
            albumArtist: 'Band X',
            data: '/music/song2.mp3',
            track: 1004,
            albumId: 77,
            artworkUri: 'content://media/external/audio/albumart/77',
          ),
        ],
        now: 123,
      );
      expect(rows, hasLength(2));
      final r1 = rows[0];
      expect(r1.path.value, '/music/song1.flac');
      expect(r1.album.value, 'Record');
      expect(r1.albumArtist.value, 'Band X');
      expect(r1.albumId.value, stableAlbumId('Record', albumArtist: 'Band X'));
      expect(r1.trackNumber.value, 3);
      expect(r1.trackTotal.value, 12);
      expect(r1.artworkKey.value, '/cache/art/1.jpg');
      expect(r1.genre.value, 'Rock');
      expect(r1.year.value, 2005);
      expect(r1.discNumber.value, 2);
      expect(r1.composer.value, 'Composer C');
      expect(r1.bitrate.value, 900000);
      expect(r1.sampleRate.value, 96000);
      expect(r1.lyrics.value, 'line1');
      expect(r1.comment.value, 'note');
      expect(r1.lastScannedAt.value, 123);

      final r2 = rows[1];
      expect(r2.albumId.value, 77);
      expect(r2.trackNumber.value, 1);
      expect(r2.trackTotal.value, 4);
    });

    test('rowsFromSongs 同一批次重复路径后者覆盖、空路径跳过', () {
      final rows = LibraryScanner.rowsFromSongs(const [
        MediaSong(title: 'Old', data: '/music/a.mp3', duration: 1000),
        MediaSong(title: 'New', data: '/music/a.mp3', duration: 2000),
        MediaSong(title: 'Bad', data: ''),
      ]);
      expect(rows, hasLength(1));
      expect(rows.single.title.value, 'New');
      expect(rows.single.durationMs.value, 2000);
      expect(rows.single.album.value, kUnknownAlbum);
      expect(rows.single.albumArtist.value, '');
    });

    test('ScannedAudioEntry.fromMap 与 rowsFromFolderPick 保留 SAF 扩展字段', () {
      final entry = ScannedAudioEntry.fromMap({
        'path': 'content://tree/song.flac',
        'title': 'Song 1',
        'artist': 'Singer A',
        'album': 'Record',
        'duration': '180000',
        'track': '3',
        'trackTotal': 12,
        'albumArtist': 'Band X',
        'genre': 'Rock',
        'year': '2005',
        'discNumber': 2,
        'composer': 'Composer C',
        'bitrate': 900000,
        'sampleRate': 44100,
        'artworkUri': '/cache/art/9.jpg',
        'lyrics': 'line1',
        'comment': 'note',
      });
      expect(entry.durationMs, 180000);
      expect(entry.trackNumber, 3);
      expect(entry.trackTotal, 12);
      expect(entry.year, 2005);
      expect(entry.albumArtist, 'Band X');
      expect(entry.artworkUri, '/cache/art/9.jpg');

      final rows = LibraryScanner.rowsFromFolderPick(
        MediaFolderPick(uri: 'content://tree/root', entries: [entry]),
        now: 7,
      );
      final r = rows.single;
      expect(r.title.value, 'Song 1');
      expect(r.albumArtist.value, 'Band X');
      expect(r.genre.value, 'Rock');
      expect(r.year.value, 2005);
      expect(r.discNumber.value, 2);
      expect(r.composer.value, 'Composer C');
      expect(r.bitrate.value, 900000);
      expect(r.sampleRate.value, 44100);
      expect(r.lyrics.value, 'line1');
      expect(r.comment.value, 'note');
      expect(r.artworkKey.value, '/cache/art/9.jpg');
    });

    test('readAudioFileMetadata 对损坏文件回退为文件名', () {
      final dir = Directory.systemTemp.createTempSync('wplayer_audio_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'broken song.mp3'))
        ..writeAsBytesSync(const [1, 2, 3, 4]);
      final meta = readAudioFileMetadata(file);
      expect(meta.title, 'broken song');
      expect(meta.durationMs, 0);
      expect(meta.albumArtist, isNull);
      expect(meta.hasArtwork, isFalse);
      final meta2 = readAudioFileMetadata(file, fallbackTitle: '自定义标题');
      expect(meta2.title, '自定义标题');
    });

    test('rowsFromLocalPaths 入库新字段并保持默认值', () {
      final dir = Directory.systemTemp.createTempSync('wplayer_audio_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'fallback.Track.mp3'))
        ..writeAsBytesSync(const [1, 2, 3]);
      final rows = rowsFromLocalPaths([file.path], 55, artworkDir: dir.path);
      final r = rows.single;
      expect(r.title.value, 'fallback.Track');
      expect(r.artist.value, kUnknownArtist);
      expect(r.album.value, kUnknownAlbum);
      expect(r.albumId.value, 0);
      expect(r.albumArtist.value, '');
      expect(r.year.value, 0);
      expect(r.bitrate.value, 0);
      expect(r.sampleRate.value, 0);
      expect(r.trackTotal.value, 0);
      expect(r.artworkKey.value, '');
      expect(r.lastScannedAt.value, 55);
    });
  });

  group('数据库读写与 upsert 保留 id', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late LibraryScanner scanner;

    setUp(() {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      scanner = LibraryScanner(repo);
    });

    tearDown(() async {
      await db.close();
    });

    test('新字段完整入库并读出', () async {
      await scanner.mergeTracks([_fullTrack(artworkKey: '/cache/art/1.jpg')]);
      final tracks = await repo.allTracks();
      expect(tracks, hasLength(1));
      final t = tracks.single;
      expect(t.trackTotal, 2);
      expect(t.albumArtist, 'Band X');
      expect(t.genre, 'Rock / Indie');
      expect(t.year, 2005);
      expect(t.discNumber, 1);
      expect(t.composer, 'Composer C');
      expect(t.bitrate, 900000);
      expect(t.sampleRate, 44100);
      expect(t.lyrics, 'line1\nline2');
      expect(t.comment, 'note');
      expect(t.artworkKey, '/cache/art/1.jpg');
      expect(t.qualitySummary, 'FLAC · 900 kbps · 44.1 kHz');
    });

    test('重复扫描同一路径保留 id，我的歌单 / 最近播放 / 队列引用仍然有效', () async {
      await scanner.mergeTracks([_fullTrack(title: 'Old Title', artworkKey: '')]);
      final original = (await repo.allTracks()).single;
      final playlistId = await repo.createPlaylist('My List');
      expect(await repo.addToPlaylist(playlistId, original.id), isTrue);
      await repo.markPlayed(original.id, at: DateTime.fromMillisecondsSinceEpoch(1000));
      await repo.savePlayerState(
        queueIds: [original.id],
        currentIndex: 0,
        positionMs: 500,
        shuffle: false,
        loopMode: 'order',
      );

      final updatedCount = await scanner.mergeTracks([
        _fullTrack(
          title: 'New Title',
          album: 'Record',
          albumId: 1,
          artworkKey: '/cache/art/new.jpg',
          genre: 'Jazz',
          year: 2010,
        ),
      ]);
      expect(updatedCount, 1);

      final now = await repo.allTracks();
      expect(now, hasLength(1));
      expect(now.single.id, original.id);
      expect(now.single.title, 'New Title');
      expect(now.single.genre, 'Jazz');
      expect(now.single.artworkKey, '/cache/art/new.jpg');

      final playlistTracks = await repo.playlistTracks(playlistId);
      expect(playlistTracks.single.id, original.id);
      expect(playlistTracks.single.title, 'New Title');
      expect(await repo.playlistTrackCounts(), {playlistId: 1});

      final recent = await repo.recentTracks();
      expect(recent.single.id, original.id);
      expect(recent.single.title, 'New Title');

      final state = await repo.loadPlayerState();
      expect(LibraryRepository.decodeQueueIds(state!.queueIds), [original.id]);
      final byIds = await repo.tracksByIds([original.id]);
      expect(byIds[original.id]!.title, 'New Title');
    });

    test('同一批次重复路径：先插入后更新，只留一行后者生效', () async {
      final count = await repo.upsertTracks([
        TracksCompanion.insert(
          title: const Value('First'),
          artist: const Value('A'),
          album: const Value('Album'),
          albumId: const Value(1),
          durationMs: const Value(1000),
          path: '/music/dup.mp3',
          trackNumber: const Value(1),
          artworkKey: const Value(''),
          lastScannedAt: const Value(1),
        ),
        TracksCompanion.insert(
          title: const Value('Second'),
          artist: const Value('A'),
          album: const Value('Album'),
          albumId: const Value(1),
          durationMs: const Value(2000),
          path: '/music/dup.mp3',
          trackNumber: const Value(2),
          artworkKey: const Value(''),
          lastScannedAt: const Value(2),
        ),
      ]);
      expect(count, 2);
      final all = await repo.allTracks();
      expect(all, hasLength(1));
      expect(all.single.title, 'Second');
      expect(all.single.trackNumber, 2);
      expect(all.single.durationMs, 2000);
    });

    test('tracksByArtist 同时匹配专辑歌手，专辑内按碟号 / 曲目号排序', () async {
      await scanner.mergeTracks([
        _fullTrack(
          title: 'D2-1',
          artist: 'Guest',
          albumArtist: 'Band X',
          albumId: 1,
          discNumber: 2,
          trackNumber: 1,
          path: '/m/3.flac',
        ),
        _fullTrack(
          title: 'D1-2',
          artist: 'Singer A',
          albumArtist: 'Band X',
          albumId: 1,
          discNumber: 1,
          trackNumber: 2,
          path: '/m/2.flac',
        ),
        _fullTrack(
          title: 'D1-1',
          artist: 'Singer A',
          albumArtist: 'Band X',
          albumId: 1,
          discNumber: 1,
          trackNumber: 1,
          path: '/m/1.flac',
        ),
      ]);
      final byAlbum = await repo.tracksByAlbum(1);
      expect(byAlbum.map((t) => t.title), ['D1-1', 'D1-2', 'D2-1']);
      final byArtist = await repo.tracksByArtist('Band X');
      expect(byArtist, hasLength(3));
      final byTrackArtist = await repo.tracksByArtist('Guest');
      expect(byTrackArtist.map((t) => t.title), ['D2-1']);
    });
  });

  group('搜索 / 排序与分组聚合', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late FakePlayerService fake;
    late ProviderContainer container;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      fake = FakePlayerService();
      await LibraryScanner(repo).mergeTracks([
        _fullTrack(
          title: 'Alpha',
          artist: 'Singer A',
          album: 'Record',
          albumId: 1,
          artworkKey: '',
          genre: 'Rock / Indie',
          year: 2005,
          composer: 'Bach',
          path: '/music/a.flac',
        ),
        _fullTrack(
          title: 'Beta',
          artist: 'Singer B',
          album: 'Record',
          albumId: 1,
          artworkKey: '/cache/art/b.jpg',
          genre: 'Jazz',
          year: 2010,
          composer: 'Mozart',
          bitrate: 320000,
          sampleRate: 48000,
          path: '/music/b.mp3',
        ),
        _fullTrack(
          title: 'Gamma',
          artist: 'Band X',
          album: 'Other',
          albumId: 2,
          genre: '',
          year: 0,
          path: '/music/c.m4a',
        ),
      ]);
      await repo.setSetting('marker', '1');
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('applyLibraryFilter 匹配专辑歌手 / 流派 / 年份 / 作曲 / 扩展名', () {
      final tracks = [
        _fullTrack(title: 'Alpha', albumArtist: 'Band X', genre: 'Rock / Indie', year: 2005, composer: 'Bach', path: '/m/a.FLAC'),
        _fullTrack(title: 'Beta', albumArtist: 'Other Band', genre: 'Jazz', year: 2010, composer: 'Mozart', path: '/m/b.mp3'),
      ];
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: 'band x')).map((t) => t.title), ['Alpha']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: 'indie')).map((t) => t.title), ['Alpha']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: '2005')).map((t) => t.title), ['Alpha']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(query: 'mozart')).map((t) => t.title), ['Beta']);
      expect(applyLibraryFilter(tracks, const LibraryFilter(extension: 'flac')).map((t) => t.title), ['Alpha']);
    });

    test('sortTracks 按年份（新→旧、未知最后）/ 格式 / 歌手 / 标题排序', () {
      final tracks = [
        _fullTrack(title: 'b', artist: 'Zed', album: 'M', year: 0, path: '/m/b.mp3'),
        _fullTrack(title: 'A', artist: 'Amy', album: 'X', year: 2001, path: '/m/a.flac'),
        _fullTrack(title: 'c', artist: 'Amy', album: 'X', year: 2010, path: '/m/c.m4a'),
      ];
      expect(sortTracks(tracks, LibrarySortMode.defaultOrder), same(tracks));
      expect(sortTracks(tracks, LibrarySortMode.year).map((t) => t.title), ['c', 'A', 'b']);
      expect(sortTracks(tracks, LibrarySortMode.format).map((t) => t.title), ['A', 'c', 'b']);
      expect(sortTracks(tracks, LibrarySortMode.artist).map((t) => t.title), ['A', 'c', 'b']);
      expect(sortTracks(tracks, LibrarySortMode.title).map((t) => t.title), ['A', 'b', 'c']);
      expect(LibrarySortMode.values.map((m) => m.label), ['默认排序', '按标题', '按歌手', '按专辑', '按年份', '按格式']);
    });

    test('albumGroupsProvider 汇总专辑歌手 / 年份 / 流派 / 音质并优先按专辑歌手展示', () async {
      await container.read(libraryProvider.future);
      final groups = container.read(albumGroupsProvider);
      expect(groups.map((g) => g.name), ['Other', 'Record']);

      final other = groups[0];
      expect(other.artist, 'Band X');
      expect(other.albumArtist, 'Band X');
      expect(other.year, 0);
      expect(other.genre, '');

      final record = groups[1];
      expect(record.artist, 'Band X'); // 曲目歌手不同，但有统一专辑歌手
      expect(record.albumArtist, 'Band X');
      expect(record.year, 2005); // 取首个非零年份
      expect(record.genre, 'Rock / Indie / Jazz');
      expect(record.quality, 'FLAC · 900 kbps · 44.1 kHz'); // 首个曲目的音质摘要
      expect(record.artworkKey, '/cache/art/b.jpg');
      expect(record.trackCount, 2);
      expect(record.tracks.map((t) => t.title), ['Alpha', 'Beta']);
    });

    test('artistGroupsProvider 取组内首张封面作为头像', () async {
      await container.read(libraryProvider.future);
      final groups = container.read(artistGroupsProvider);
      final singerA = groups.firstWhere((g) => g.name == 'Singer A');
      expect(singerA.artworkKey, '');
      final singerB = groups.firstWhere((g) => g.name == 'Singer B');
      expect(singerB.artworkKey, '/cache/art/b.jpg');
      final band = groups.firstWhere((g) => g.name == 'Band X');
      expect(band.albumCount, 1);
    });

    test('filteredLibraryProvider 配合排序模式生效', () async {
      await container.read(libraryProvider.future);
      container.read(librarySortProvider.notifier).setMode(LibrarySortMode.year);
      expect(container.read(filteredLibraryProvider).map((t) => t.title), ['Beta', 'Alpha', 'Gamma']);
      container.read(libraryFilterProvider.notifier).setQuery('jazz');
      expect(container.read(filteredLibraryProvider).map((t) => t.title), ['Beta']);
    });
  });

  group('元信息 UI 展示', () {
    late AppDatabase db;
    late FakePlayerService fake;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      fake = FakePlayerService();
      await LibraryScanner(LibraryRepository(db)).mergeTracks([
        _fullTrack(
          title: 'Song 1',
          artist: 'Singer A',
          album: 'Record',
          albumId: 1,
          trackNumber: 1,
          artworkKey: '',
          path: '/music/song1.flac',
        ),
        _fullTrack(
          title: 'Song 2',
          artist: 'Singer B',
          album: 'Record',
          albumId: 1,
          trackNumber: 2,
          genre: 'Jazz',
          year: 2010,
          bitrate: 320000,
          sampleRate: 48000,
          path: '/music/song2.mp3',
        ),
      ]);
    });

    tearDown(() async {
      await db.close();
    });

    Widget app() => ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            playerServiceProvider.overrideWithValue(fake),
          ],
          child: const MaterialApp(home: HomePage()),
        );

    testWidgets('曲目行展示 歌手 · 专辑，歌曲信息弹窗展示完整标签', (tester) async {
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Singer A · Record'), findsOneWidget);
      expect(find.text('Singer B · Record'), findsOneWidget);

      await tester.tap(find.byTooltip('歌曲菜单').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('歌曲信息'),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('歌曲信息'));
      await tester.pumpAndSettle();
      expect(find.text('专辑歌手'), findsOneWidget);
      expect(find.text('Band X'), findsWidgets);
      expect(find.text('流派'), findsOneWidget);
      expect(find.text('Rock / Indie'), findsOneWidget);
      expect(find.text('年份'), findsOneWidget);
      expect(find.text('2005'), findsWidgets);
      expect(find.text('曲目'), findsOneWidget);
      expect(find.text('1 / 2'), findsOneWidget);
      expect(find.text('碟号'), findsOneWidget);
      expect(find.text('作曲 / 词曲'), findsOneWidget);
      expect(find.text('Composer C'), findsOneWidget);
      expect(find.text('音质'), findsOneWidget);
      expect(find.text('FLAC · 900 kbps · 44.1 kHz'), findsWidgets);
      expect(find.text('内嵌歌词'), findsOneWidget);
      expect(find.text('有（2 行）'), findsOneWidget);
      expect(find.text('备注'), findsOneWidget);
      expect(find.text('note'), findsOneWidget);
      expect(find.text('/music/song1.flac'), findsOneWidget);
    });

    testWidgets('专辑网格展示年份，专辑详情展示年份 / 流派 / 音质', (tester) async {
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('专辑'));
      await tester.pumpAndSettle();
      expect(find.text('Band X · 2 首 · 2005'), findsOneWidget);

      await tester.tap(find.text('Record'));
      await tester.pumpAndSettle();
      expect(find.text('2005 · Rock / Indie / Jazz · FLAC · 900 kbps · 44.1 kHz'), findsOneWidget);
      // 专辑详情内曲目同样带封面占位与副标题。
      expect(find.text('Singer A · Record'), findsOneWidget);
    });

    testWidgets('搜索支持流派 / 年份 / 专辑歌手', (tester) async {
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField).first;
      await tester.enterText(field, 'jazz');
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsNothing);
      expect(find.text('Song 2'), findsOneWidget);

      await tester.enterText(field, '2010');
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsNothing);
      expect(find.text('Song 2'), findsOneWidget);

      await tester.enterText(field, 'band x');
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.text('Song 2'), findsOneWidget);
    });
  });
}
