import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/audio_file_scanner.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/play_mode.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/services/files/file_actions.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/file_actions_provider.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/player_provider.dart';
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/ui/pages/home_page.dart';

import 'support/fake_player_service.dart';

class _FakeFileChecker implements TrackFileChecker {
  _FakeFileChecker(this.missing);

  final Set<String> missing;
  List<String>? checked;

  @override
  Future<Set<String>> missingPaths(Iterable<String> paths) async {
    checked = paths.toList();
    return missing;
  }
}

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

Track _track(int id, String title, String path) => Track(
      id: id,
      title: title,
      artist: 'Artist',
      album: 'Album',
      albumId: 1,
      durationMs: 180000,
      path: path,
      artworkKey: '',
      trackNumber: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('扫描时过滤录音与语音', () {
    test('明确的录音/语音目录与文件名会被过滤', () {
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Recordings/meeting.m4a',
          title: 'Meeting',
          artist: 'Someone',
          durationMs: 180000,
        ),
        isTrue,
      );
      expect(
        isLikelyRecordingOrVoice(path: '/storage/emulated/0/录音/20240101_120000.mp3'),
        isTrue,
      );
      expect(
        isLikelyRecordingOrVoice(
          path: 'content://com.android.externalstorage.documents/tree/primary%3AMusic/document/primary%3AMusic%2FVoice%20Memos%2Fnote.m4a',
        ),
        isTrue,
      );
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/MicroMsg/voice2/abc.amr',
        ),
        isTrue,
      );
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Download/REC_20240101_120000.m4a',
          durationMs: 180000,
        ),
        isTrue,
      );
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Download/新录音 3.m4a',
          durationMs: 180000,
        ),
        isTrue,
      );
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Download/talk.m4a',
          title: '微信语音',
          durationMs: 180000,
        ),
        isTrue,
      );
    });

    test('短时长且无标签的弱标签音频会被过滤，有音乐标签则保留', () {
      // 8 秒、无封面、无歌手、标题等于文件名：像语音片段。
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Download/clip.m4a',
          title: 'clip',
          durationMs: 8000,
        ),
        isTrue,
      );
      // 有歌手标签：保留。
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Download/clip.m4a',
          title: 'clip',
          artist: 'Artist',
          durationMs: 8000,
        ),
        isFalse,
      );
      // 有封面：保留。
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Download/clip.m4a',
          title: 'clip',
          hasArtwork: true,
          durationMs: 8000,
        ),
        isFalse,
      );
      // 正常时长：保留。
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Download/song.mp3',
          title: 'song',
          durationMs: 180000,
        ),
        isFalse,
      );
      // 曲目号非零：更像专辑中的曲目，保留。
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Download/track01.mp3',
          title: 'track01',
          durationMs: 8000,
          trackNumber: 1,
        ),
        isFalse,
      );
    });

    test('普通音乐与 MicroMsg/Download 路径不被误判', () {
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Android/data/com.tencent.mm/MicroMsg/Download/d.m4a',
          title: 'Song',
          artist: 'Artist',
          album: 'Album',
          durationMs: 180000,
        ),
        isFalse,
      );
      expect(
        isLikelyRecordingOrVoice(
          path: '/storage/emulated/0/Music/歌手 - 歌名.flac',
          title: '歌名',
          artist: '歌手',
          album: '专辑',
          durationMs: 240000,
          trackNumber: 2,
        ),
        isFalse,
      );
    });

    test('rowsFromSongs 过滤录音、保留音乐并继续按路径去重', () {
      final rows = LibraryScanner.rowsFromSongs(const [
        MediaSong(
          data: '/storage/emulated/0/Recordings/meeting.m4a',
          title: 'Meeting',
          artist: 'A',
          duration: 180000,
        ),
        MediaSong(
          data: '/storage/emulated/0/Voice Memos/note.m4a',
          title: 'Note',
          duration: 180000,
        ),
        MediaSong(
          data: '/storage/emulated/0/Download/clip.m4a',
          title: 'clip',
          duration: 5000,
        ),
        MediaSong(
          data: '/storage/emulated/0/Music/real.mp3',
          title: 'Real Song',
          artist: 'Artist',
          album: 'Album',
          duration: 180000,
        ),
        // 同一路径的后一条覆盖前一条（且仍正常保留）。
        MediaSong(
          data: '/storage/emulated/0/Music/real.mp3',
          title: 'Real Song New',
          artist: 'Artist',
          album: 'Album',
          duration: 190000,
        ),
      ]);
      expect(rows, hasLength(1));
      expect(rows.single.path.value, '/storage/emulated/0/Music/real.mp3');
      expect(rows.single.title.value, 'Real Song New');
      expect(rows.single.durationMs.value, 190000);
    });

    test('rowsFromLocalPaths 跳过录音目录与录音文件名，保留普通文件', () {
      final dir = Directory.systemTemp.createTempSync('wplayer_filter_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final recDir = Directory('${dir.path}/Recordings')..createSync();
      final musicDir = Directory('${dir.path}/Music')..createSync();
      final audio = List<int>.generate(32, (i) => i);
      final inRecordings = File('${recDir.path}/meeting.m4a')..writeAsBytesSync(audio);
      final recordingName = File('${musicDir.path}/REC_20240101_120000.m4a')
        ..writeAsBytesSync(audio);
      final normal = File('${musicDir.path}/normal_track.mp3')..writeAsBytesSync(audio);

      final rows = rowsFromLocalPaths(
        [inRecordings.path, recordingName.path, normal.path],
        123,
      );
      expect(rows, hasLength(1));
      expect(rows.single.path.value, normal.path);
    });
  });

  group('启动时校验曲库文件存在性', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late FakePlayerService fake;
    late _FakeFileChecker checker;
    late ProviderContainer container;

    setUp(() async {
      db = AppDatabase(openInMemoryDatabase());
      repo = LibraryRepository(db);
      await LibraryScanner(repo).mergeTracks([
        _track(0, 'Keep', '/music/keep.mp3'),
        _track(0, 'Gone 1', '/music/gone1.mp3'),
        _track(0, 'Gone 2', '/music/gone2.mp3'),
      ]);
      fake = FakePlayerService();
      checker = _FakeFileChecker({'/music/gone1.mp3', '/music/gone2.mp3'});
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          trackFileCheckerProvider.overrideWithValue(checker),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('pruneMissingFiles 删除缺失文件并级联清理我的歌单 / 最近 / 播放快照', () async {
      final tracks = await repo.allTracks();
      final keep = tracks.firstWhere((t) => t.title == 'Keep');
      final gone1 = tracks.firstWhere((t) => t.title == 'Gone 1');
      final gone2 = tracks.firstWhere((t) => t.title == 'Gone 2');
      final playlistId = await repo.createPlaylist('通勤收藏');
      await repo.addTracksToPlaylist(playlistId, [keep.id, gone1.id, gone2.id]);
      await repo.markPlayed(gone1.id, at: DateTime(2024, 1, 1));
      await repo.markPlayed(keep.id, at: DateTime(2024, 1, 2));
      await repo.savePlayerState(
        queueIds: [keep.id, gone1.id, gone2.id],
        currentIndex: 1,
        positionMs: 30000,
        shuffle: false,
        loopMode: PlayMode.loopAll.storageKey,
      );

      final removed = await container.read(libraryProvider.notifier).pruneMissingFiles();
      expect(removed, 2);
      expect(checker.checked, containsAll(['/music/keep.mp3', '/music/gone1.mp3', '/music/gone2.mp3']));

      final library = await container.read(libraryProvider.future);
      expect(library.map((t) => t.title), ['Keep']);

      final playlistTracks = await repo.playlistTracks(playlistId);
      expect(playlistTracks.map((t) => t.title), ['Keep']);

      final recent = await repo.recentTracks();
      expect(recent.map((t) => t.title), ['Keep']);

      final snapshot = await repo.loadPlayerState();
      expect(snapshot, isNotNull);
      expect(LibraryRepository.decodeQueueIds(snapshot!.queueIds), [keep.id]);
      expect(snapshot.currentIndex, 0);
    });

    test('没有缺失文件时不删除任何曲目，测试环境原生校验保守返回空集合', () async {
      final allBefore = await repo.allTracks();
      final native = NativeTrackFileChecker();
      expect(await native.missingPaths(['/music/keep.mp3']), isEmpty);

      // 用返回空集合的检查器模拟文件都存在。
      final providerContainer = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playerServiceProvider.overrideWithValue(fake),
          trackFileCheckerProvider.overrideWithValue(_FakeFileChecker(const {})),
        ],
      );
      addTearDown(providerContainer.dispose);
      final removed = await providerContainer.read(libraryProvider.notifier).pruneMissingFiles();
      expect(removed, 0);
      expect((await repo.allTracks()).length, allBefore.length);
    });

    testWidgets('HomePage 启动先移除失效曲目再恢复队列，且不会自动播放', (tester) async {
      final tracks = await repo.allTracks();
      final keep = tracks.firstWhere((t) => t.title == 'Keep');
      final gone1 = tracks.firstWhere((t) => t.title == 'Gone 1');
      final gone2 = tracks.firstWhere((t) => t.title == 'Gone 2');
      final playlistId = await repo.createPlaylist('通勤收藏');
      await repo.addTracksToPlaylist(playlistId, [keep.id, gone1.id, gone2.id]);
      await repo.markPlayed(gone1.id, at: DateTime(2024, 1, 1));
      await repo.markPlayed(keep.id, at: DateTime(2024, 1, 2));
      await repo.savePlayerState(
        queueIds: [keep.id, gone1.id, gone2.id],
        currentIndex: 1,
        positionMs: 30000,
        shuffle: false,
        loopMode: PlayMode.loopAll.storageKey,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            playerServiceProvider.overrideWithValue(fake),
            equalizerChannelProvider.overrideWithValue(_FakeEq()),
            settingsStoreProvider.overrideWithValue(MemorySettingsStore()),
            autoScanOnEmptyLibraryProvider.overrideWithValue(false),
            trackFileCheckerProvider.overrideWithValue(checker),
          ],
          child: const MaterialApp(home: HomePage()),
        ),
      );
      await tester.pumpAndSettle();

      final element = tester.element(find.byType(HomePage));
      final liveContainer = ProviderScope.containerOf(element);
      expect((await repo.allTracks()).map((t) => t.title), ['Keep']);
      expect((await repo.playlistTracks(playlistId)).map((t) => t.title), ['Keep']);
      expect((await repo.recentTracks()).map((t) => t.title), ['Keep']);

      final snap = liveContainer.read(playerProvider);
      expect(snap.queue.map((t) => t.title), ['Keep']);
      expect(snap.current?.title, 'Keep');
      expect(snap.playing, isFalse);
      expect(fake.playCalls, 0);
    });
  });
}
