import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../domain/models/play_mode.dart';
import '../../domain/models/track.dart';
import '../../services/audio/player_service.dart';
import 'library_provider.dart';
import 'recent_provider.dart';

final playerServiceProvider = Provider<PlayerService>((ref) {
  final service = PlayerService();
  ref.onDispose(service.dispose);
  return service;
});

/// 播放器状态：队列、当前索引、播放中、进度、播放模式、睡眠定时器。
class PlayerNotifier extends Notifier<PlaybackSnapshot> {
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<int?>? _indexSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<ProcessingState>? _processingSub;
  Timer? _sleepTicker;

  List<Track> _queue = const [];

  /// 最近一次写入 recent_plays 的曲目：连续进度事件不重复写，
  /// 同一曲目暂停后再继续播放也不会重复刷新时间。
  int? _lastRecordedTrackId;

  /// 持久化节流：位置事件很频繁，最多每 2 秒写一次队列快照。
  DateTime _lastPersistAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 是否已经尝试从数据库恢复上次队列。
  bool _restoreTried = false;

  /// 来自播放器的真实播放状态 / 处理状态（单一事实来源）。
  ///
  /// [state.playing] 只是这些流的镜像；UI 绝不自行推算。这样可避免
  /// “音频在播放但按钮显示暂停/暂停不了”这类状态漂移。
  bool _playing = false;
  ProcessingState _processing = ProcessingState.idle;

  PlayerService get _service => ref.read(playerServiceProvider);

  @override
  PlaybackSnapshot build() {
    _positionSub ??= _service.positionStream.listen((p) {
      // 进度事件只更新位置，绝不回退播放状态（单一事实来源）。
      state = state.copyWith(position: p);
      _persistThrottled();
    });
    _playingSub ??= _service.playingStream.listen((playing) {
      _playing = playing;
      state = state.copyWith(playing: playing);
      _persist();
    });
    _indexSub ??= _service.currentIndexStream.listen(_onIndexChanged);
    _durationSub ??= _service.durationStream.listen((d) {
      state = state.copyWith(
        duration: d ?? Duration(milliseconds: state.current?.durationMs ?? 0),
      );
    });
    // 处理状态（加载/缓冲/就绪/播完）只用于同步真实状态：自然播完时播放器会
    // 发 playing=false，这里再把状态归位，避免 UI 停在“正在播放”。
    _processingSub ??= _service.processingStateStream.listen((p) {
      _processing = p;
      if (p == ProcessingState.completed) {
        _playing = false;
        if (state.playing) state = state.copyWith(playing: false);
      }
    });
    ref.onDispose(() {
      _positionSub?.cancel();
      _playingSub?.cancel();
      _indexSub?.cancel();
      _durationSub?.cancel();
      _processingSub?.cancel();
      _sleepTicker?.cancel();
    });
    return const PlaybackSnapshot();
  }

  /// 当前曲目 index 变化。
  ///
  /// 关键：只有“当前曲目真的变了（按 id/path 判定）”才清零进度并记录播放。
  /// 切换播放模式（尤其开启/关闭随机）时 just_audio 会重排队列并再次抛出
  /// 同一个 index 事件，若把位置归零就会造成“进度/动画重置一下又回到原位”。
  void _onIndexChanged(int? i) {
    if (i == null || i < 0 || i >= _queue.length) return;
    final track = _queue[i];
    final cur = state.current;
    final sameTrack = cur != null && cur.id == track.id && cur.path == track.path;
    if (sameTrack) {
      // 同一曲目（可能只是队列重排导致 index 变化）：保持进度不动。
      if (state.index != i) state = state.copyWith(index: i, current: track);
      return;
    }
    state = state.copyWith(
      index: i,
      current: track,
      position: Duration.zero,
      duration: Duration(milliseconds: track.durationMs),
      hasNext: _computeHasNext(i, state.loopMode, state.shuffle),
      hasPrevious: _computeHasPrevious(i, state.loopMode, state.shuffle),
    );
    _recordPlayed(track);
    _syncHandlerQueue();
    _persist();
  }

  bool _computeHasNext(int index, LoopMode loop, bool shuffle) {
    if (index < 0 || _queue.length <= 1) return false;
    return shuffle || index < _queue.length - 1 || loop != LoopMode.off;
  }

  bool _computeHasPrevious(int index, LoopMode loop, bool shuffle) {
    if (index < 0 || _queue.length <= 1) return false;
    return shuffle || index > 0 || loop == LoopMode.all;
  }

  /// 用给定队列和起始位置开始播放；[startPosition] 非空时从该进度续播（书签续播）。
  Future<void> playQueue(List<Track> queue, int index, {Duration? startPosition}) async {
    if (queue.isEmpty) return;
    _queue = List.unmodifiable(queue);
    final safeIndex = index.clamp(0, queue.length - 1);
    final start = queue[safeIndex];
    final begin = startPosition == null || startPosition < Duration.zero ? Duration.zero : startPosition;
    state = state.copyWith(
      queueLength: queue.length,
      queue: _queue,
      index: safeIndex,
      current: start,
      position: begin,
      duration: Duration(milliseconds: start.durationMs),
      hasNext: safeIndex < queue.length - 1 || state.loopMode != LoopMode.off,
      hasPrevious: safeIndex > 0 || state.loopMode == LoopMode.all,
    );
    // 先记一次最近播放：不依赖原生播放器回调，播放刚开始就会出现在最近播放里。
    _recordPlayed(start);
    _persist();
    // 先把队列/当前曲目同步到 MediaSession（通知栏/锁屏元数据就绪），再起播。
    _syncHandlerQueue();
    try {
      await _service.setQueue(queue, safeIndex);
      await _service.setPlayMode(state.playMode);
      if (begin > Duration.zero) await _service.seek(begin);
      // just_audio 的 play() 返回的 Future 会一直挂起到暂停/停止才完成，
      // 绝不能 await（否则调用方会被卡住）；这里只发起播放。
      unawaited(_service.play());
    } catch (_) {
      // 文件缺失/解码失败等：播放状态保持不变，不向 UI 抛异常。
    }
  }

  /// 曲目被删除/移出曲库后同步当前播放队列：
  ///  - 删除的曲目不在队列中：无操作；
  ///  - 删除当前曲目：切到队列中下一首（没有了则回到末尾），队列清空时停止并清空状态；
  ///  - 只删除其它曲目：保持当前曲目与播放状态，仅重排队列。
  Future<void> removeTracks(Iterable<int> ids) async {
    final removed = {for (final id in ids) if (id > 0) id};
    if (removed.isEmpty || _queue.isEmpty) return;
    final oldQueue = _queue;
    final remaining = [for (final t in oldQueue) if (!removed.contains(t.id)) t];
    if (remaining.length == oldQueue.length) return;
    final oldIndex = state.index;
    final currentId = state.current?.id;
    if (remaining.isEmpty) {
      _queue = const [];
      state = state.copyWith(
        queueLength: 0,
        queue: const [],
        index: -1,
        clearCurrent: true,
        playing: false,
        position: Duration.zero,
        duration: Duration.zero,
        hasNext: false,
        hasPrevious: false,
      );
      try {
        await _service.pause();
      } catch (_) {}
      _syncHandlerQueue();
      try {
        await ref.read(libraryRepositoryProvider).clearPlayerState();
      } catch (_) {}
      return;
    }
    final currentRemoved = currentId != null && removed.contains(currentId);
    if (currentRemoved) {
      // 取原队列中位于被删当前曲目之后的第一首仍存在的曲目；没有则取剩余最后一首。
      Track? nextTrack;
      for (var i = oldIndex + 1; i < oldQueue.length; i++) {
        if (!removed.contains(oldQueue[i].id)) {
          nextTrack = oldQueue[i];
          break;
        }
      }
      final newIndex = nextTrack == null
          ? remaining.length - 1
          : remaining.indexWhere((t) => t.id == nextTrack!.id);
      _lastRecordedTrackId = null;
      await _replaceQueue(remaining, newIndex < 0 ? 0 : newIndex, seekCurrent: true);
      final now = state.current;
      if (now != null) _recordPlayed(now);
      return;
    }
    final removedBefore = oldIndex < 0
        ? 0
        : oldQueue.take(oldIndex).where((t) => removed.contains(t.id)).length;
    final newIndex = ((oldIndex < 0 ? 0 : oldIndex - removedBefore)).clamp(0, remaining.length - 1);
    await _replaceQueue(remaining, newIndex);
  }

  /// 喜欢 / 评分 / 书签等曲目状态变化后，用曲库里的最新曲目对象刷新当前队列与当前曲目。
  Future<void> syncLibraryTracks() async {
    if (_queue.isEmpty) return;
    try {
      final all = await ref.read(libraryRepositoryProvider).allTracks();
      final byId = {for (final t in all) t.id: t};
      final updated = [for (final t in _queue) byId[t.id] ?? t];
      _queue = List.unmodifiable(updated);
      final cur = state.index >= 0 && state.index < _queue.length ? _queue[state.index] : state.current;
      state = state.copyWith(queue: _queue, current: cur);
    } catch (_) {
      // 同步失败保留旧快照。
    }
  }

  /// 启动时恢复上次的播放队列与进度（不自动开始播放，停在原位置）。
  ///
  /// 只在首次调用时执行；曲目已不在曲库（被删除/路径变更）的项会被跳过，
  /// 队列全部失效时清空快照。返回是否恢复出了当前曲目。
  Future<bool> restoreLastSession() async {
    if (_restoreTried) return state.current != null;
    _restoreTried = true;
    try {
      final repo = ref.read(libraryRepositoryProvider);
      final saved = await repo.loadPlayerState();
      if (saved == null) return false;
      final ids = LibraryRepositoryCodec.decodeQueueIds(saved.queueIds);
      if (ids.isEmpty) return false;
      final byId = await repo.tracksByIds(ids);
      final queue = [for (final id in ids) ?byId[id]];
      if (queue.isEmpty) {
        await repo.clearPlayerState();
        return false;
      }
      // 原索引可能因缺失曲目而偏移：按原当前曲目 id 重新定位，找不到时夹到合法范围。
      final savedCurrentId = saved.currentIndex >= 0 && saved.currentIndex < ids.length
          ? ids[saved.currentIndex]
          : null;
      var index = savedCurrentId == null ? saved.currentIndex : queue.indexWhere((t) => t.id == savedCurrentId);
      if (index < 0) index = saved.currentIndex.clamp(0, queue.length - 1);
      final track = queue[index];
      final mode = PlayMode.parse(saved.loopMode);
      final pos = Duration(milliseconds: saved.positionMs < 0 ? 0 : saved.positionMs);
      _queue = List.unmodifiable(queue);
      state = state.copyWith(
        queueLength: queue.length,
        queue: _queue,
        index: index,
        current: track,
        position: pos,
        duration: Duration(milliseconds: track.durationMs),
        playMode: mode,
        shuffle: mode.shuffleEnabled,
        loopMode: mode.loop,
        hasNext: index < queue.length - 1 || mode.loop != LoopMode.off,
        hasPrevious: index > 0 || mode.loop == LoopMode.all,
      );
      try {
        await _service.setQueue(queue, index);
        await _service.setPlayMode(mode);
        if (pos > Duration.zero) {
          final dur = Duration(milliseconds: track.durationMs);
          if (dur <= Duration.zero || pos < dur) await _service.seek(pos);
        }
      } catch (_) {
        // 恢复播放器失败时仍保留 UI 状态（可再次点击播放）。
      }
      // 恢复出的队列/当前曲目也同步到 MediaSession（起播前通知栏元数据就绪）。
      _syncHandlerQueue();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 当前队列的便捷 getter。
  List<Track> get queue => _queue;

  /// “下一首播放”：把曲目插到当前曲目之后（已存在时移动位置），不打断当前播放。
  Future<void> playNext(Track track) async {
    final list = [..._queue];
    final current = state.current;
    final existing = list.indexWhere((t) => t.id == track.id);
    final wasCurrent = current != null && track.id == current.id;
    if (existing >= 0) {
      if (wasCurrent) return; // 当前曲目本身就是“下一首”，无需移动
      list.removeAt(existing);
    }
    final curIdx = current == null ? -1 : list.indexWhere((t) => t.id == current.id);
    final insertAt = curIdx < 0 ? 0 : curIdx + 1;
    list.insert(insertAt.clamp(0, list.length), track);
    // 当前曲目在队列中的新索引保持不变（插在它后面）。
    await _replaceQueue(list, curIdx < 0 ? 0 : curIdx);
  }

  /// 把一批曲目加入队列末尾（去重：已在队列中的曲目跳过）。
  Future<int> addToQueue(List<Track> tracks) async {
    final existing = {for (final t in _queue) t.id};
    final added = [for (final t in tracks) if (existing.add(t.id)) t];
    if (added.isEmpty) return 0;
    final list = [..._queue, ...added];
    await _replaceQueue(list, state.index < 0 ? 0 : state.index);
    return added.length;
  }

  /// 从队列移除一项（不能移除当前正在播放的曲目时返回 false）。
  Future<bool> removeFromQueue(int index) async {
    if (index < 0 || index >= _queue.length) return false;
    if (index == state.index && _queue.length == 1) return false;
    final list = [..._queue]..removeAt(index);
    // 若移除的是当前曲目之后的项，当前索引不变；若移除当前曲目本身，切到下一个（或末尾）。
    var newIndex = state.index;
    if (index < state.index) {
      newIndex = state.index - 1;
    } else if (index == state.index) {
      newIndex = state.index.clamp(0, list.length - 1);
    }
    final currentChanged = index == state.index;
    await _replaceQueue(list, newIndex, seekCurrent: currentChanged);
    return true;
  }

  /// 清空当前播放队列并停止播放（用户手动清空播放列表）。
  Future<void> clearQueue() async {
    if (_queue.isEmpty && state.current == null) return;
    _queue = const [];
    state = state.copyWith(
      queueLength: 0,
      queue: const [],
      index: -1,
      clearCurrent: true,
      playing: false,
      position: Duration.zero,
      duration: Duration.zero,
      hasNext: false,
      hasPrevious: false,
    );
    _lastRecordedTrackId = null;
    try {
      await _service.pause();
    } catch (_) {}
    _syncHandlerQueue();
    try {
      await ref.read(libraryRepositoryProvider).clearPlayerState();
    } catch (_) {}
  }

  /// 用新队列替换当前队列（不改变播放状态；当前曲目若仍在队列中则保持）。
  Future<void> _replaceQueue(List<Track> list, int index, {bool seekCurrent = false}) async {
    _queue = List.unmodifiable(list);
    final safeIndex = list.isEmpty ? -1 : index.clamp(0, list.length - 1);
    final current = safeIndex >= 0 ? list[safeIndex] : null;
    state = state.copyWith(
      queueLength: list.length,
      queue: _queue,
      index: safeIndex,
      current: current,
      clearCurrent: current == null,
      hasNext: safeIndex >= 0 && (safeIndex < list.length - 1 || state.loopMode != LoopMode.off),
      hasPrevious: safeIndex > 0 || state.loopMode == LoopMode.all,
    );
    _persist();
    if (list.isEmpty) return;
    try {
      if (seekCurrent) {
        await _service.setQueue(list, safeIndex);
        unawaited(_service.play());
      } else {
        await _service.setQueueOnly(list, safeIndex);
        if (state.playing) unawaited(_service.play());
      }
    } catch (_) {
      // 队列重建失败不影响 UI 状态。
    }
    _syncHandlerQueue();
  }

  /// 同一曲目在已记录后不重复写入；切歌/起播时调用，按曲目 id 去重。
  void _recordPlayed(Track track) {
    if (track.id <= 0) return; // 未入库曲目没有 id，无法写入 recent_plays
    if (_lastRecordedTrackId == track.id) return;
    _lastRecordedTrackId = track.id;
    unawaited(_writePlayed(track.id));
  }

  Future<void> _writePlayed(int trackId) async {
    try {
      final repo = ref.read(libraryRepositoryProvider);
      await repo.markPlayed(trackId);
      if (!ref.mounted) return;
      // 最近播放页（若正在显示）自动刷新。
      final recent = ref.read(recentPlaysProvider.notifier);
      unawaited(recent.refresh());
    } catch (_) {
      // 写入失败不影响播放。
    }
  }

  /// 播放 / 暂停切换：依据**真实播放状态**决定方向，并处理“播完停在结尾”的情形
  /// ——此时再点播放会先回到开头再播放（否则 just_audio 在 completed 态不会重播）。
  Future<void> toggle() async {
    if (_playing) {
      await pause();
      return;
    }
    if (_processing == ProcessingState.completed) {
      try {
        await _service.seek(Duration.zero);
      } catch (_) {}
      state = state.copyWith(position: Duration.zero);
    }
    await play();
  }

  Future<void> play() async {
    // 播完态下直接 play 无效，先归零。
    if (_processing == ProcessingState.completed) {
      try {
        await _service.seek(Duration.zero);
      } catch (_) {}
      state = state.copyWith(position: Duration.zero);
    }
    await _service.play();
  }

  Future<void> pause() => _service.pause();
  Future<void> next() => _service.next();
  Future<void> previous() => _service.previous();
  Future<void> seek(Duration position) => _service.seek(position);

  /// 兼容旧接口：开关随机（在随机与顺序播放间切换）。
  ///
  /// 内部改为直接翻转独立的 shuffle 维度（循环维度保持不变）。
  Future<void> toggleShuffle() async => setShuffleEnabled(!state.shuffle);

  /// 独立设置随机开关（左侧随机键）：只改 shuffle，不动循环、不动进度。
  Future<void> setShuffleEnabled(bool enabled) async {
    final loop = state.loopMode;
    state = state.copyWith(
      shuffle: enabled,
      playMode: PlayMode.from(shuffle: enabled, loop: loop),
      hasNext: _computeHasNext(state.index, loop, enabled),
      hasPrevious: _computeHasPrevious(state.index, loop, enabled),
    );
    try {
      await _service.setShuffleModeEnabled(enabled);
    } catch (_) {}
    _syncHandlerPlayMode(state.playMode);
    _persist();
  }

  /// 独立设置循环模式（右侧循环键）：只改 loop，不动随机、不动进度。
  Future<void> setLoopModeValue(LoopMode loop) async {
    final shuffle = state.shuffle;
    state = state.copyWith(
      loopMode: loop,
      playMode: PlayMode.from(shuffle: shuffle, loop: loop),
      hasNext: _computeHasNext(state.index, loop, shuffle),
      hasPrevious: _computeHasPrevious(state.index, loop, shuffle),
    );
    try {
      await _service.setLoopMode(loop);
    } catch (_) {}
    _syncHandlerPlayMode(state.playMode);
    _persist();
  }

  /// 循环键：顺序(off) -> 列表(all) -> 单曲(one) -> 顺序。不重建队列、不动进度。
  Future<void> cycleLoop() async {
    final next = switch (state.loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };
    await setLoopModeValue(next);
  }

  /// 兼容旧接口：在三种循环模式间循环（顺序 -> 列表循环 -> 单曲循环）。
  Future<void> cycleLoopMode() async {
    final nextMode = switch (state.playMode) {
      PlayMode.order => PlayMode.loopAll,
      PlayMode.loopAll => PlayMode.loopOne,
      PlayMode.loopOne || PlayMode.shuffle => PlayMode.order,
    };
    await setPlayMode(nextMode);
  }

  /// 设置播放模式（顺序 / 列表循环 / 单曲循环 / 随机），同步到播放器并持久化。
  Future<void> setPlayMode(PlayMode mode) async {
    state = state.copyWith(
      playMode: mode,
      shuffle: mode.shuffleEnabled,
      loopMode: mode.loop,
      hasNext: _computeHasNext(state.index, mode.loop, mode.shuffleEnabled),
      hasPrevious: _computeHasPrevious(state.index, mode.loop, mode.shuffleEnabled),
    );
    try {
      await _service.setPlayMode(mode);
    } catch (_) {
      // 播放器未就绪时只更新状态。
    }
    _syncHandlerPlayMode(mode);
    _persist();
  }

  /// 切换到下一个播放模式（顺序 -> 列表循环 -> 单曲循环 -> 随机 -> 顺序）。
  Future<void> cyclePlayMode() => setPlayMode(state.playMode.next);

  /// 开始睡眠定时器（分钟）；到点后自动暂停。
  void startSleepTimer(int minutes) {
    _sleepTicker?.cancel();
    _sleepTicker = null;
    if (minutes <= 0) {
      state = state.copyWith(sleepMinimum: 0, sleepRemaining: 0);
      return;
    }
    var remaining = minutes * 60;
    state = state.copyWith(sleepMinimum: minutes, sleepRemaining: remaining * 1000);
    _sleepTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      remaining--;
      if (remaining <= 0) {
        timer.cancel();
        _sleepTicker = null;
        state = state.copyWith(sleepMinimum: 0, sleepRemaining: 0);
        unawaited(_service.pause());
      } else {
        state = state.copyWith(sleepRemaining: remaining * 1000);
      }
    });
  }

  /// 取消睡眠定时器。
  void cancelSleepTimer() {
    _sleepTicker?.cancel();
    _sleepTicker = null;
    state = state.copyWith(sleepMinimum: 0, sleepRemaining: 0);
  }

  /// 用新队列替换当前队列（拖拽排序后）。
  Future<void> reorder(int oldIndex, int newIndex) async {
    final list = [..._queue];
    if (oldIndex < newIndex) newIndex -= 1;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    _queue = List.unmodifiable(list);
    state = state.copyWith(queueLength: list.length, queue: _queue);
    if (state.current != null) {
      final i = list.indexOf(state.current!);
      if (i >= 0) {
        try {
          await _service.setQueueOnly(list, i);
          state = state.copyWith(index: i);
        } catch (_) {
          // 重排队列失败不影响当前播放状态。
        }
      }
    }
    _persist();
  }

  /// 同步当前队列到 audio_service 的 MediaSession（通知栏/锁屏标题与列表）。
  void _syncHandlerQueue() {
    try {
      final handler = ref.read(audioServiceHandlerProvider);
      if (handler != null) handler.syncMediaQueue(_queue, state.index);
    } catch (_) {}
  }

  /// 同步播放模式（循环/随机）到 MediaSession（蓝牙设备/系统控件显示）。
  void _syncHandlerPlayMode(PlayMode mode) {
    try {
      final handler = ref.read(audioServiceHandlerProvider);
      if (handler != null) handler.syncPlayMode(mode.loop, mode.shuffleEnabled);
    } catch (_) {}
  }

  /// 立即持久化队列快照（失败忽略）。
  Future<void> _persist() async {
    _lastPersistAt = DateTime.now();
    final current = state.current;
    if (current == null || _queue.isEmpty) return;
    try {
      await ref.read(libraryRepositoryProvider).savePlayerState(
            queueIds: [for (final t in _queue) t.id],
            currentIndex: state.index,
            positionMs: state.position.inMilliseconds,
            shuffle: state.shuffle,
            loopMode: state.playMode.storageKey,
          );
    } catch (_) {
      // 持久化失败不影响播放。
    }
  }

  void _persistThrottled() {
    final now = DateTime.now();
    if (now.difference(_lastPersistAt) < const Duration(seconds: 2)) return;
    unawaited(_persist());
  }
}

  /// 当前 audio_service 的 [WPlayerAudioHandler]（仅 Android/iOS 初始化成功时有值）。
final audioServiceHandlerProvider = Provider<WPlayerAudioHandler?>((ref) => null);

/// 队列 id 编解码（与 `LibraryRepository.decodeQueueIds` 一致）。
class LibraryRepositoryCodec {
  LibraryRepositoryCodec._();

  static List<int> decodeQueueIds(String raw) {
    final out = <int>[];
    final seen = <int>{};
    for (final part in raw.split(',')) {
      final id = int.tryParse(part.trim());
      if (id == null || id <= 0) continue;
      if (seen.add(id)) out.add(id);
    }
    return out;
  }
}

final playerProvider =
    NotifierProvider<PlayerNotifier, PlaybackSnapshot>(PlayerNotifier.new);

/// 当前曲目的便捷选择器（只订阅当前曲目，不触发整页重建）。
final currentTrackProvider = Provider<Track?>((ref) {
  return ref.watch(playerProvider.select((s) => s.current));
});
