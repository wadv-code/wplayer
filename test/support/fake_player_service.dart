import 'dart:async';

import 'package:just_audio/just_audio.dart';
import 'package:wplayer/domain/models/play_mode.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/audio/player_service.dart';

/// 测试用 [PlayerService]：不触碰 just_audio 平台通道，用 StreamController
/// 驱动与真实播放器一致的对外接口。
class FakePlayerService extends PlayerService {
  FakePlayerService({super.player}) : super();

  final positionCtrl = StreamController<Duration>.broadcast();
  final playingCtrl = StreamController<bool>.broadcast();
  final indexCtrl = StreamController<int?>.broadcast();
  final durationCtrl = StreamController<Duration?>.broadcast();
  final processingCtrl = StreamController<ProcessingState>.broadcast();

  List<Track> lastQueue = const [];
  int lastIndex = -1;
  int playCalls = 0;
  int pauseCalls = 0;
  int setQueueCalls = 0;
  int setQueueOnlyCalls = 0;
  int seekToIndexCalls = 0;
  int lastSeekToIndex = -1;
  PlayMode? lastPlayMode;
  final List<PlayMode> playModeCalls = [];
  Duration? lastSeek;
  int nextCalls = 0;
  int previousCalls = 0;
  bool disposed = false;

  @override
  Stream<Duration> get positionStream => positionCtrl.stream;

  @override
  Stream<bool> get playingStream => playingCtrl.stream;

  @override
  Stream<int?> get currentIndexStream => indexCtrl.stream;

  @override
  Stream<Duration?> get durationStream => durationCtrl.stream;

  @override
  Stream<ProcessingState> get processingStateStream => processingCtrl.stream;

  @override
  Future<void> setQueue(List<Track> queue, int index) async {
    setQueueCalls++;
    lastQueue = queue;
    lastIndex = index;
  }

  @override
  Future<void> setQueueOnly(List<Track> queue, int index) async {
    setQueueOnlyCalls++;
    lastQueue = queue;
    lastIndex = index;
  }

  @override
  Future<void> seekToIndex(int index) async {
    seekToIndexCalls++;
    lastSeekToIndex = index;
  }

  @override
  Future<void> play() async {
    playCalls++;
    if (!playingCtrl.isClosed) playingCtrl.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    if (!playingCtrl.isClosed) playingCtrl.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    if (!positionCtrl.isClosed) positionCtrl.add(position);
  }

  @override
  Future<void> next() async {
    nextCalls++;
  }

  @override
  Future<void> previous() async {
    previousCalls++;
  }

  @override
  Future<void> setLoopMode(LoopMode mode) async {}

  @override
  Future<void> setShuffleModeEnabled(bool enabled) async {}

  @override
  Future<void> setPlayMode(PlayMode mode) async {
    lastPlayMode = mode;
    playModeCalls.add(mode);
    await setLoopMode(mode.loop);
    await setShuffleModeEnabled(mode.shuffleEnabled);
  }

  @override
  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await positionCtrl.close();
    await playingCtrl.close();
    await indexCtrl.close();
    await durationCtrl.close();
    await processingCtrl.close();
  }
}
