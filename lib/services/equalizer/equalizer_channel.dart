import 'package:flutter/services.dart';

/// Android AudioFx 系统均衡器桥接（自定义 MethodChannel）。
/// 原生侧实现见 MainActivity.kt 的 registerEqualizerChannel；
/// 未实现（无原生端 / 测试环境）时所有调用静默降级。
class EqualizerChannel {
  EqualizerChannel({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'io.github.wadvcode.wplayer/equalizer';
  static const defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;

  Future<int> bandCount() async {
    try {
      return await _channel.invokeMethod<int>('bandCount') ?? 0;
    } on PlatformException {
      return 0;
    } on MissingPluginException {
      return 0;
    } catch (_) {
      return 0;
    }
  }

  Future<int> bandLevel(int band) async {
    try {
      return await _channel.invokeMethod<int>('bandLevel', {'band': band}) ?? 0;
    } on PlatformException {
      return 0;
    } on MissingPluginException {
      return 0;
    } catch (_) {
      return 0;
    }
  }

  Future<bool> setBandLevel(int band, int levelMb) async {
    try {
      await _channel.invokeMethod<void>('setBandLevel', {'band': band, 'level': levelMb});
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 均衡器总开关当前状态；通道不可用时返回 false。
  Future<bool> isEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('enabled') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 开关均衡器；成功返回 true。
  Future<bool> setEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setEnabled', {'enabled': enabled});
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 增益范围（毫贝，mB），返回 `(min, max)`；通道不可用时返回 (-1500, 1500)。
  Future<({int min, int max})> bandLevelRange() async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('bandLevelRange');
      if (raw != null && raw.length >= 2) {
        return (min: (raw[0] as num).toInt(), max: (raw[1] as num).toInt());
      }
    } on PlatformException {
      // fallthrough
    } on MissingPluginException {
      // fallthrough
    } catch (_) {
      // fallthrough
    }
    return (min: -1500, max: 1500);
  }


  /// 各频段中心频率（Hz）；通道不可用时返回空列表。
  Future<List<int>> centerFreqs() async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('centerFreqs');
      if (raw == null) return const [];
      return [for (final v in raw) (v as num).toInt()];
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    } catch (_) {
      return const [];
    }
  }

  // ---------------------------------------------------- B 档增强：BassBoost / PresetReverb

  /// 低音增强（BassBoost）当前强度（0..1000）；不可用时返回 0。
  Future<int> bassStrength() async {
    try {
      return await _channel.invokeMethod<int>('bassStrength') ?? 0;
    } on PlatformException {
      return 0;
    } on MissingPluginException {
      return 0;
    } catch (_) {
      return 0;
    }
  }

  /// 设置低音增强强度（0..1000）；成功返回 true。
  Future<bool> setBassStrength(int strength) async {
    try {
      await _channel.invokeMethod<void>('setBassStrength', {'strength': strength});
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 低音增强当前是否启用。
  Future<bool> bassEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('bassEnabled') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 开关低音增强；成功返回 true。
  Future<bool> setBassEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setBassEnabled', {'enabled': enabled});
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 当前混响预设（-1 表示关闭；0..5 对应 Android PresetReverb）；不可用时返回 -1。
  Future<int> reverbPreset() async {
    try {
      return await _channel.invokeMethod<int>('reverbPreset') ?? -1;
    } on PlatformException {
      return -1;
    } on MissingPluginException {
      return -1;
    } catch (_) {
      return -1;
    }
  }

  /// 设置混响预设（-1 关闭 / 0..5）；成功返回 true。
  Future<bool> setReverbPreset(int preset) async {
    try {
      await _channel.invokeMethod<void>('setReverbPreset', {'preset': preset});
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
}

const String kEqualizerChannel = EqualizerChannel.channelName;
