import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/services/audio/player_service.dart';

import 'support/fake_player_service.dart';

Track _track(int id, {String title = ''}) => Track(
      id: id,
      title: title.isEmpty ? '曲目$id' : title,
      artist: '歌手$id',
      album: '专辑$id',
      albumId: id,
      durationMs: 180000,
      path: '/sdcard/t$id.mp3',
      artworkKey: '',
      trackNumber: id,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('audioProcessingStateFor / repeatModeFor（MediaSession PlaybackState 映射）', () {
    test('just_audio 处理状态 → audio_service 处理状态', () {
      expect(audioProcessingStateFor(ProcessingState.idle), AudioProcessingState.idle);
      expect(audioProcessingStateFor(ProcessingState.loading), AudioProcessingState.loading);
      expect(audioProcessingStateFor(ProcessingState.buffering), AudioProcessingState.buffering);
      expect(audioProcessingStateFor(ProcessingState.ready), AudioProcessingState.ready);
      expect(audioProcessingStateFor(ProcessingState.completed), AudioProcessingState.completed);
    });

    test('循环模式 → MediaSession repeatMode', () {
      expect(repeatModeFor(LoopMode.off), AudioServiceRepeatMode.none);
      expect(repeatModeFor(LoopMode.one), AudioServiceRepeatMode.one);
      expect(repeatModeFor(LoopMode.all), AudioServiceRepeatMode.all);
    });
  });

  group('WPlayerAudioHandler（MediaSession 状态一致性）', () {
    late FakePlayerService service;
    late WPlayerAudioHandler handler;

    setUp(() {
      service = FakePlayerService();
      handler = WPlayerAudioHandler(service);
    });

    tearDown(() {
      unawaited(service.dispose());
    });

    Future<void> pump() async {
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
    }

    test('暂停保持 ready（STATE_PAUSED）而不是 idle，按钮切换为播放', () async {
      service.processingCtrl.add(ProcessingState.ready);
      await pump();
      // 播放中：STATE_PLAYING 形态（playing=true，pause 按钮，speed=1）。
      service.playingCtrl.add(true);
      await pump();
      expect(handler.playbackState.value.playing, isTrue);
      expect(handler.playbackState.value.processingState, AudioProcessingState.ready);
      expect(handler.playbackState.value.speed, 1.0);
      expect(
        handler.playbackState.value.controls.map((c) => c.action),
        contains(MediaAction.pause),
      );
      // 模拟音频焦点被抢 / 耳机拔出 / 用户暂停：just_audio 暂停 → playing=false。
      service.playingCtrl.add(false);
      await pump();
      // 不能落回 idle：audio_service 会把 idle 当作停止服务并撤掉通知，
      // 必须保持 ready（原生映射为 STATE_PAUSED），通知卡片保留且变播放按钮。
      expect(handler.playbackState.value.playing, isFalse);
      expect(handler.playbackState.value.processingState, AudioProcessingState.ready);
      expect(handler.playbackState.value.speed, 0.0);
      expect(
        handler.playbackState.value.controls.map((c) => c.action),
        contains(MediaAction.play),
      );
    });

    test('焦点归还（自动恢复播放）后回到 playing / speed=1', () async {
      service.processingCtrl.add(ProcessingState.ready);
      service.playingCtrl.add(false);
      await pump();
      service.playingCtrl.add(true);
      await pump();
      expect(handler.playbackState.value.playing, isTrue);
      expect(handler.playbackState.value.processingState, AudioProcessingState.ready);
      expect(handler.playbackState.value.speed, 1.0);
    });

    test('缓冲中同步为 buffering（STATE_BUFFERING），进度不推算', () async {
      service.playingCtrl.add(true);
      service.processingCtrl.add(ProcessingState.buffering);
      await pump();
      expect(handler.playbackState.value.processingState, AudioProcessingState.buffering);
      expect(handler.playbackState.value.speed, 0.0);
    });

    test('自然播完（completed）映射为 completed，播放按钮恢复', () async {
      service.processingCtrl.add(ProcessingState.ready);
      service.playingCtrl.add(true);
      await pump();
      service.playingCtrl.add(false);
      service.processingCtrl.add(ProcessingState.completed);
      await pump();
      expect(handler.playbackState.value.playing, isFalse);
      expect(handler.playbackState.value.processingState, AudioProcessingState.completed);
      expect(
        handler.playbackState.value.controls.map((c) => c.action),
        contains(MediaAction.play),
      );
    });

    test('syncMediaQueue：队列 / queueIndex / 当前曲目元数据就绪', () async {
      final queue = [_track(5, title: '山丘'), _track(7, title: '夜空中最亮的星'), _track(9)];
      handler.syncMediaQueue(queue, 1);
      await pump();
      expect(handler.queue.value.length, 3);
      expect(handler.queue.value[1].title, '夜空中最亮的星');
      expect(handler.playbackState.value.queueIndex, 1);
      expect(handler.mediaItem.value!.title, '夜空中最亮的星');
      expect(handler.mediaItem.value!.artist, '歌手7');
      // 切歌（currentIndex 变化）后 mediaItem 跟随更新。
      service.indexCtrl.add(2);
      await pump();
      expect(handler.mediaItem.value!.title, '曲目9');
      expect(handler.playbackState.value.queueIndex, 2);
      // 非法索引不更新当前曲目。
      service.indexCtrl.add(99);
      await pump();
      expect(handler.mediaItem.value!.title, '曲目9');
    });

    test('syncPlayMode：循环/随机模式同步到 MediaSession（蓝牙可显示）', () async {
      handler.syncPlayMode(LoopMode.all, true);
      expect(handler.playbackState.value.repeatMode, AudioServiceRepeatMode.all);
      expect(handler.playbackState.value.shuffleMode, AudioServiceShuffleMode.all);
      handler.syncPlayMode(LoopMode.off, false);
      expect(handler.playbackState.value.repeatMode, AudioServiceRepeatMode.none);
      expect(handler.playbackState.value.shuffleMode, AudioServiceShuffleMode.none);
      handler.syncPlayMode(LoopMode.one, false);
      expect(handler.playbackState.value.repeatMode, AudioServiceRepeatMode.one);
    });

    test('seek 转发给 PlayerService 并重发状态（updatePosition 跟进）', () async {
      service.processingCtrl.add(ProcessingState.ready);
      handler.syncMediaQueue([_track(1)], 0);
      await pump();
      await handler.seek(const Duration(seconds: 30));
      await pump();
      expect(service.lastSeek, const Duration(seconds: 30));
    });

    test('系统控制事件走 PlayerService（通知栏/媒体键的通路）', () async {
      handler.syncMediaQueue([_track(1), _track(2)], 0);
      await pump();
      await handler.play();
      await handler.pause();
      await handler.skipToNext();
      await handler.skipToPrevious();
      expect(service.playCalls, 1);
      expect(service.pauseCalls, 1);
      expect(service.nextCalls, 1);
      expect(service.previousCalls, 1);
    });
  });

  group('just_audio 中断/拔耳机默认处理未被关闭（源码一致性防回归）', () {
    // just_audio 默认 handleInterruptions=true：音频焦点被抢时暂停、归还时恢复，
    // ACTION_AUDIO_BECOMING_NOISY（拔耳机）时暂停；handleAudioSessionActivation=true
    // 在起播时申请焦点。本组防止未来误传 false 关掉系统级行为。
    test('PlayerService 构造 AudioPlayer 时未禁用中断处理', () {
      final src = File('lib/services/audio/player_service.dart').readAsStringSync();
      expect(src.contains('handleInterruptions'), isFalse,
          reason: 'PlayerService 不得传 handleInterruptions:false（会关闭音频焦点/拔耳机自动暂停）');
      expect(src.contains('handleAudioSessionActivation'), isFalse,
          reason: 'PlayerService 不得传 handleAudioSessionActivation:false（会关闭焦点申请）');
    });

    test('handler 用 processingStateStream 驱动 MediaSession（非 playing 推导）', () {
      final src = File('lib/services/audio/player_service.dart').readAsStringSync();
      expect(src.contains('processingStateStream.listen'), isTrue);
      expect(src.contains('AudioProcessingState.idle'), isTrue,
          reason: '映射函数应显式处理 idle 分支');
    });
  });
}
