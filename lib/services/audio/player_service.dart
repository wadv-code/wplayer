import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter/services.dart' show rootBundle;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'dart:async';
import 'dart:io';

import '../../domain/models/play_mode.dart';
import '../../domain/models/track.dart';

/// 通知栏 / 锁屏媒体控件的当前曲目（标题、歌手、时长）。
class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.current,
    this.playing = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.queueLength = 0,
    this.index = -1,
    this.shuffle = false,
    this.loopMode = LoopMode.off,
    this.queue = const [],
    this.playMode = PlayMode.order,
    this.sleepMinimum = 0,
    this.sleepRemaining = 0,
    this.hasNext = false,
    this.hasPrevious = false,
  });

  final Track? current;
  final bool playing;
  final Duration position;
  final Duration duration;
  final int queueLength;
  final int index;
  final bool shuffle;
  final LoopMode loopMode;

  /// 当前播放队列（只读快照）。
  final List<Track> queue;

  /// 当前播放模式（顺序 / 列表循环 / 单曲循环 / 随机）。
  final PlayMode playMode;

  /// 睡眠定时器：设定分钟数（0 表示未开启）与剩余毫秒数。
  final int sleepMinimum;
  final int sleepRemaining;

  /// 是否有上一首 / 下一首（用于按钮置灰）。
  final bool hasNext;
  final bool hasPrevious;

  bool get sleepActive => sleepRemaining > 0;

  PlaybackSnapshot copyWith({
    Track? current,
    bool? playing,
    Duration? position,
    Duration? duration,
    int? queueLength,
    int? index,
    bool? shuffle,
    LoopMode? loopMode,
    List<Track>? queue,
    PlayMode? playMode,
    int? sleepMinimum,
    int? sleepRemaining,
    bool? hasNext,
    bool? hasPrevious,
    bool clearCurrent = false,
  }) {
    return PlaybackSnapshot(
      current: clearCurrent ? null : (current ?? this.current),
      playing: playing ?? this.playing,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      queueLength: queueLength ?? this.queueLength,
      index: index ?? this.index,
      shuffle: shuffle ?? this.shuffle,
      loopMode: loopMode ?? this.loopMode,
      queue: queue ?? this.queue,
      playMode: playMode ?? this.playMode,
      sleepMinimum: sleepMinimum ?? this.sleepMinimum,
      sleepRemaining: sleepRemaining ?? this.sleepRemaining,
      hasNext: hasNext ?? this.hasNext,
      hasPrevious: hasPrevious ?? this.hasPrevious,
    );
  }
}

/// just_audio 封装：只暴露 setQueue / play / pause / seek 等必要操作。
class PlayerService {
  PlayerService({AudioPlayer? player})
      : _player = player ?? AudioPlayer();

  final AudioPlayer _player;

  AudioPlayer get raw => _player;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<bool> get playingStream => _player.playingStream;
  Stream<int?> get currentIndexStream => _player.currentIndexStream;
  Stream<Duration?> get durationStream => _player.durationStream;

  /// 播放完成事件（自然播完一首，用于顺序播放到末尾停止等）。
  Stream<ProcessingState> get processingStateStream => _player.processingStateStream;

  Future<void> setQueue(List<Track> queue, int index) async {
    final sources = [
      for (final t in queue)
        t.path.startsWith('content://') ? AudioSource.uri(Uri.parse(t.path)) : AudioSource.file(t.path),
    ];
    await _player.setAudioSources(sources, initialIndex: index);
  }

  /// 只重建队列（不改变播放位置/播放状态），用于插入“下一首播放”或移除队列项。
  Future<void> setQueueOnly(List<Track> queue, int index) async {
    final sources = [
      for (final t in queue)
        t.path.startsWith('content://') ? AudioSource.uri(Uri.parse(t.path)) : AudioSource.file(t.path),
    ];
    await _player.setAudioSources(sources, initialIndex: index);
  }

  /// 跳到队列指定索引（并重新播放）。
  Future<void> seekToIndex(int index) => _player.seek(Duration.zero, index: index);

  Future<void> play() => _player.play();
  Future<void> pause() => _player.pause();
  Future<void> seek(Duration position) => _player.seek(position);
  Future<void> next() async {
    if (_player.hasNext) await _player.seekToNext();
  }

  Future<void> previous() async {
    if (_player.hasPrevious) await _player.seekToPrevious();
  }

  Future<void> setLoopMode(LoopMode mode) => _player.setLoopMode(mode);
  Future<void> setShuffleModeEnabled(bool enabled) =>
      _player.setShuffleModeEnabled(enabled);
  Future<void> setPlayMode(PlayMode mode) async {
    await _player.setLoopMode(mode.loop);
    await _player.setShuffleModeEnabled(mode.shuffleEnabled);
  }

  Future<void> dispose() => _player.dispose();
}

/// [initPlayerSession] 的结果：播放服务 + 可选的 audio_service handler。
class PlayerSession {
  const PlayerSession(this.service, [this.handler]);

  final PlayerService service;
  final WPlayerAudioHandler? handler;
}

/// 应用启动时初始化 audio_service（后台前台服务、通知栏/锁屏/媒体键），
/// 返回与 audio_service 共用的 [PlayerService]（以及 handler，用于同步 MediaSession 队列）。
///
/// 桌面上（测试/开发）没有 audio_service 的原生实现，直接返回普通 [PlayerService]；
/// 初始化失败时也降级，保证播放器本身可用。
Future<PlayerSession> initPlayerSession() async {
  if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS)) {
    try {
      final handler = await AudioService.init(
        builder: () => WPlayerAudioHandler(PlayerService()),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'io.github.wadvcode.wplayer.channel',
          androidNotificationChannelName: 'wPlayer 播放',
          androidNotificationIcon: 'drawable/ic_stat_wplayer',
          notificationColor: Color(0xFF29B6F6),
        ),
      );
      // AudioService.init 返回的就是 builder 构造的 WPlayerAudioHandler。
      return PlayerSession(handler.player, handler);
    } catch (_) {
      // 降级为纯本地播放器。
    }
  }
  return PlayerSession(PlayerService());
}

/// 兼容旧接口：只返回 [PlayerService]。
Future<PlayerService> initPlayerService() async => (await initPlayerSession()).service;

/// 通知栏 / 系统媒体卡片无封面时的兜底封面来源：应用资源里的品牌 mark
///（assets/branding/wplayer_mark.png）。audio_service 只支持 content:// / file:// /
/// http(s) 三种 artUri（Android 侧经 BitmapFactory 或 openFileDescriptor 加载），
/// 所以启动时把它拷到应用缓存目录、以 file:// URI 提供（见
/// [WPlayerAudioHandler._prepareFallbackArtUri]）。资源被 AGP 9 资源收缩器丢弃导致过
/// 通知崩溃，见 docs/analysis/design.md 第 9 节。
const kFallbackArtAsset = 'assets/branding/wplayer_mark.png';

/// just_audio 处理状态 → audio_service 处理状态（audio_service 原生侧映射为
/// Android PlaybackState：buffering→STATE_BUFFERING、ready/completed→
/// STATE_PLAYING / STATE_PAUSED（按 playing）、idle→STATE_NONE，见
/// audio_service AudioService.java setState）。
AudioProcessingState audioProcessingStateFor(ProcessingState state) => switch (state) {
      ProcessingState.idle => AudioProcessingState.idle,
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    };

/// just_audio LoopMode → audio_service 重复模式（同步到 MediaSession，
/// 系统控件/蓝牙设备显示当前循环状态）。
AudioServiceRepeatMode repeatModeFor(LoopMode mode) => switch (mode) {
      LoopMode.off => AudioServiceRepeatMode.none,
      LoopMode.one => AudioServiceRepeatMode.one,
      LoopMode.all => AudioServiceRepeatMode.all,
    };

/// 曲目 → audio_service [MediaItem]（通知栏/锁屏/系统媒体卡片的元数据）。
///
/// 封面 [MediaItem.artUri]：优先曲目自带的 artworkKey（`content://` / `file://` URI，
/// 或映射为 `file://` 的绝对路径），没有封面时回退 [fallbackArtUri]（品牌 mark 缓存
/// 文件，由 handler 启动时准备）；两者皆无时不设封面。
/// [duration] 非正数时置 null（时长未知，交给系统按 PlaybackState 推算）。
MediaItem mediaItemForTrack(
  Track track, {
  required Duration? duration,
  int index = -1,
  int queueLength = 0,
  Uri? fallbackArtUri,
}) {
  final key = track.artworkKey.trim();
  Uri? artUri;
  if (key.startsWith('content://') || key.startsWith('file://') || key.startsWith('http')) {
    artUri = Uri.parse(key);
  } else if (key.startsWith('/')) {
    artUri = Uri.parse('file://$key');
  } else {
    artUri = fallbackArtUri;
  }
  return MediaItem(
    id: track.path,
    title: track.title,
    artist: track.artist,
    album: track.album,
    genre: track.genre.isEmpty ? null : track.genre,
    duration: (duration == null || duration <= Duration.zero) ? null : duration,
    artUri: artUri,
    extras: {
      'index': index,
      'queueLength': queueLength,
    },
  );
}

/// audio_service 的 MediaHandler：把后台控制（通知栏/锁屏/蓝牙键）转给 PlayerService。
class WPlayerAudioHandler extends BaseAudioHandler {
  WPlayerAudioHandler(this.player) {
    // 把 just_audio 的播放状态同步到 MediaSession（通知栏/锁屏）。
    _playingSub = player.playingStream.listen((playing) {
      _syncState(playing: playing);
    });
    // 当前曲目变化（切歌/自然播完切下一首）时同步通知栏标题/歌手/时长。
    _indexSub = player.currentIndexStream.listen((index) {
      final queue = _queue;
      if (index == null || index < 0 || index >= queue.length) return;
      _emitMediaItem(queue[index], index, queue.length);
      _syncState();
    });
    _durationSub = player.durationStream.listen((d) {
      final track = _currentTrack;
      if (track == null) return;
      final duration = (d == null || d <= Duration.zero)
          ? Duration(milliseconds: track.durationMs)
          : d;
      mediaItem.add(mediaItemForTrack(track, index: _queueIndex, queueLength: _queue.length, duration: duration, fallbackArtUri: _fallbackArtUri));
    });
    // 处理状态（加载/缓冲/就绪/播完）同步到 MediaSession：暂停时保持 ready
    // （STATE_PAUSED，通知卡片保留且按钮变播放），缓冲时 STATE_BUFFERING，
    // 不能落到 idle（audio_service 会把 idle 当作停服务、撤掉通知）。
    _processingSub = player.processingStateStream.listen((p) {
      _processing = audioProcessingStateFor(p);
      _syncState();
    });
    // 兜底封面：把 assets 里的品牌 mark 拷到缓存目录（audio_service 只认 file:// /
    // content:// / http(s)），就绪后补发一次当前曲目的 MediaItem。
    unawaited(_prepareFallbackArtUri().then((uri) {
      if (uri == null) return;
      _fallbackArtUri = uri;
      final track = _currentTrack;
      if (track != null && track.artworkKey.trim().isEmpty) {
        _emitMediaItem(track, _queueIndex, _queue.length);
      }
    }));
  }

  final PlayerService player;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<int?>? _indexSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<ProcessingState>? _processingSub;
  List<Track> _queue = const [];
  int _queueIndex = -1;
  Track? _currentTrack;
  bool _playing = false;
  Uri? _fallbackArtUri;

  /// 最近一次同步的 just_audio 处理状态（idle/loading/buffering/ready/completed）。
  AudioProcessingState _processing = AudioProcessingState.idle;

  /// 无封面曲目使用的兜底封面：assets 品牌 mark 的缓存文件（file:// URI）。
  Future<Uri?> _prepareFallbackArtUri() async {
    try {
      final data = await rootBundle.load(kFallbackArtAsset);
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}wplayer_mark_notification.png');
      if (!file.existsSync() || file.lengthSync() != data.lengthInBytes) {
        await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      }
      return Uri.file(file.path);
    } catch (_) {
      return null;
    }
  }

  void _syncState({bool? playing}) {
    _playing = playing ?? _playing;
    final queue = _queue;
    final index = _queueIndex;
    playbackState.add(
      playbackState.value.copyWith(
        playing: _playing,
        processingState: _processing,
        controls: [
          if (_playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToPrevious,
          MediaControl.skipToNext,
        ],
        // 暴露 seek（通知栏/系统媒体卡片进度条可拖动）；updatePosition 只在状态
        // 变化时更新（audio_service 不建议高频刷新），系统按 speed 自行推算。
        systemActions: const {MediaAction.seek},
        updatePosition: player.raw.position,
        // speed=1 时系统按时间推算进度；暂停/缓冲时置 0（进度静止）。
        speed: (_playing && _processing == AudioProcessingState.ready) ? 1.0 : 0.0,
        queueIndex: (index >= 0 && index < queue.length) ? index : null,
      ),
    );
  }

  void _emitMediaItem(Track track, int index, int queueLength) {
    _currentTrack = track;
    _queueIndex = index;
    mediaItem.add(mediaItemForTrack(
      track,
      index: index,
      queueLength: queueLength,
      duration: Duration(milliseconds: track.durationMs),
      fallbackArtUri: _fallbackArtUri,
    ));
  }

  /// 设置 MediaSession 队列并更新当前曲目（播放开始/切歌时调用）。
  void syncMediaQueue(List<Track> queue, int index) {
    _queue = List.unmodifiable(queue);
    final items = <MediaItem>[];
    for (var i = 0; i < _queue.length; i++) {
      final t = _queue[i];
      items.add(mediaItemForTrack(
        t,
        index: i,
        queueLength: _queue.length,
        duration: Duration(milliseconds: t.durationMs),
        fallbackArtUri: _fallbackArtUri,
      ));
    }
    this.queue.add(items);
    if (index >= 0 && index < _queue.length) {
      _emitMediaItem(_queue[index], index, _queue.length);
      _syncState();
    }
  }

  /// 把播放模式（循环/随机）同步到 MediaSession（系统控件/蓝牙设备可显示）。
  void syncPlayMode(LoopMode loopMode, bool shuffle) {
    playbackState.add(
      playbackState.value.copyWith(
        repeatMode: repeatModeFor(loopMode),
        shuffleMode: shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
      ),
    );
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() async {
    await player.pause();
    await _playingSub?.cancel();
    _playingSub = null;
    await _indexSub?.cancel();
    _indexSub = null;
    await _durationSub?.cancel();
    _durationSub = null;
    await _processingSub?.cancel();
    _processingSub = null;
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    await player.seek(position);
    // 拖动进度后立即同步一次位置（平时只在播放状态变化时更新）。
    _syncState();
  }

  @override
  Future<void> skipToNext() => player.next();

  @override
  Future<void> skipToPrevious() => player.previous();
}
