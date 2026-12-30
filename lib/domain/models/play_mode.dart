import 'package:just_audio/just_audio.dart';

import 'track.dart';

/// 播放模式（顺序 / 列表循环 / 单曲循环 / 随机）。
///
/// 映射到 just_audio：顺序 = LoopMode.off + 不随机；列表循环 = LoopMode.all；
/// 单曲循环 = LoopMode.one；随机 = LoopMode.all + shuffle（列表内随机循环）。
enum PlayMode {
  order('顺序播放'),
  loopAll('列表循环'),
  loopOne('单曲循环'),
  shuffle('随机播放');

  const PlayMode(this.label);

  final String label;

  /// 下一次点击“播放模式”按钮循环到的模式：顺序 -> 列表循环 -> 单曲循环 -> 随机 -> 顺序。
  PlayMode get next => switch (this) {
        PlayMode.order => PlayMode.loopAll,
        PlayMode.loopAll => PlayMode.loopOne,
        PlayMode.loopOne => PlayMode.shuffle,
        PlayMode.shuffle => PlayMode.order,
      };

  LoopMode get loop => switch (this) {
        PlayMode.order => LoopMode.off,
        PlayMode.loopAll => LoopMode.all,
        PlayMode.loopOne => LoopMode.one,
        PlayMode.shuffle => LoopMode.all,
      };

  bool get shuffleEnabled => this == PlayMode.shuffle;

  /// 由 just_audio 的 shuffle / loopMode 反推模式（列表循环与随机都对应 LoopMode.all，靠 shuffle 区分）。
  static PlayMode from({required bool shuffle, required LoopMode loop}) {
    if (loop == LoopMode.one) return PlayMode.loopOne;
    if (shuffle) return PlayMode.shuffle;
    if (loop == LoopMode.all) return PlayMode.loopAll;
    return PlayMode.order;
  }

  /// 持久化字符串（每个模式对应唯一字符串，与旧持久化字段 `loopMode` 兼容）。
  String get storageKey => name;

  static PlayMode parse(String? raw) {
    for (final m in PlayMode.values) {
      if (m.name == raw) return m;
    }
    return PlayMode.order;
  }
}

/// 睡眠定时器的状态：定时总时长、剩余时间（由 [SleepTimerNotifier] 每秒递减）。
class SleepTimerState {
  const SleepTimerState({this.total, this.remaining});

  /// 设定的总时长（null 表示未开启）。
  final Duration? total;

  /// 剩余时间（null 表示未开启；到 0 时触发暂停并清空）。
  final Duration? remaining;

  bool get active => remaining != null;
}

/// 睡眠定时器：到点后自动暂停播放。
///
/// 通过注入的 `onExpire` 回调暂停播放器，方便测试（不需要真实计时器等待）。
class SleepTimerNotifier {
  SleepTimerState _state = const SleepTimerState();
  void Function()? _onExpire;

  SleepTimerState get state => _state;

  void bind(void Function() onExpire) {
    _onExpire = onExpire;
  }

  /// 开始/重设定时（分钟）。分钟数 <= 0 视为关闭。
  void start(int minutes) {
    if (minutes <= 0) {
      cancel();
      return;
    }
    final d = Duration(minutes: minutes);
    _state = SleepTimerState(total: d, remaining: d);
  }

  void cancel() {
    _state = const SleepTimerState();
  }

  /// 推进 [elapsed]（由 [SleepTimerNotifier.tick] 调用），到 0 时触发一次回调。
  void tick(Duration elapsed) {
    final rem = _state.remaining;
    if (rem == null) return;
    final next = rem - elapsed;
    if (next <= Duration.zero) {
      _state = const SleepTimerState();
      _onExpire?.call();
    } else {
      _state = SleepTimerState(total: _state.total, remaining: next);
    }
  }
}

/// 播放队列项：加入队列时的曲目 + 是否用户显式“下一首播放”。
class QueueItem {
  const QueueItem({required this.track, this.played = false});

  final Track track;
  final bool played;
}
