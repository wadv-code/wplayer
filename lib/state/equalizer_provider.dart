import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/equalizer/equalizer_channel.dart';
import 'settings_provider.dart';

/// 内置均衡器预设：低 / 中 / 高三点增益曲线（dB），按设备实际频段数线性插值展开。
enum EqPreset {
  flat('平坦', 0, 0, 0),
  rock('摇滚', 4, 1, 3),
  pop('流行', 2, 3, 2),
  jazz('爵士', 3, 1, 2),
  classical('古典', 2, 0, 3),
  vocal('人声', 0, 3, 1),
  bass('重低音', 6, 1, 0),
  treble('高音增强', 0, 1, 5);

  const EqPreset(this.label, this.low, this.mid, this.high);

  final String label;

  /// 低 / 中 / 高增益（dB），范围约 [-6, 6]。
  final int low;
  final int mid;
  final int high;

  List<int> get gainsDb => [low, mid, high];

  /// 把三点曲线按频段数展开（0 → low，中间 → mid，末位 → high，其余线性插值）。
  List<int> gainsForBands(int bandCount) {
    if (bandCount <= 0) return const [];
    if (bandCount == 1) return [low];
    final out = <int>[];
    for (var i = 0; i < bandCount; i++) {
      final t = i / (bandCount - 1);
      final double v;
      if (t <= 0.5) {
        v = low + (mid - low) * (t * 2);
      } else {
        v = mid + (high - mid) * ((t - 0.5) * 2);
      }
      out.add(v.round());
    }
    return out;
  }
}

/// 用户保存的自定义均衡器预设（一组各频段增益，dB）。
class EqCustomPreset {
  const EqCustomPreset({required this.name, required this.gains});

  final String name;
  final List<int> gains;

  Map<String, dynamic> toJson() => {'name': name, 'gains': gains};

  static EqCustomPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final gains = raw['gains'];
    if (name is! String || name.trim().isEmpty || gains is! List) return null;
    return EqCustomPreset(
      name: name,
      gains: [for (final g in gains) if (g is num) g.round()],
    );
  }
}

/// 混响预设（对应 Android PresetReverb）。
enum ReverbOption {
  none('关闭', -1),
  smallRoom('小房间', 0),
  mediumRoom('中房间', 1),
  largeRoom('大房间', 2),
  mediumHall('中厅', 3),
  largeHall('大厅', 4),
  plate('板式', 5);

  const ReverbOption(this.label, this.value);

  final String label;
  final int value;
}

/// 均衡器通道可替换：测试里用 `overrideWithValue` 注入假实现。
final equalizerChannelProvider = Provider<EqualizerChannel>(
  (ref) => EqualizerChannel(),
);

const String kSettingEqPresets = 'audio.eq.customPresets';

/// 均衡器状态：全频段增益 + 预设 + BassBoost 低音增强 + PresetReverb 混响。
class EqualizerState {
  const EqualizerState({
    this.enabled = false,
    this.bandGains = const [0, 0, 0],
    this.freqs = const [],
    this.preset,
    this.customPresetName,
    this.customPresets = const [],
    this.available = false,
    this.minDb = -12,
    this.maxDb = 12,
    this.bassEnabled = false,
    this.bassStrength = 0,
    this.reverbPreset = -1,
  });

  final bool enabled;

  /// 各频段增益（dB），长度 = 设备实际频段数（不可用时为 3 个 0）。
  final List<int> bandGains;

  /// 各频段中心频率（Hz），空表示未知。
  final List<int> freqs;

  /// 与当前增益匹配的内置预设；null 表示未匹配内置预设。
  final EqPreset? preset;

  /// 与当前增益匹配的自定义预设名；null 表示未匹配。
  final String? customPresetName;

  /// 已保存的自定义预设列表（持久化到设置存储）。
  final List<EqCustomPreset> customPresets;

  /// 原生通道是否可用；不可用时页面只读展示默认值。
  final bool available;
  final int minDb;
  final int maxDb;

  /// BassBoost 低音增强开关与强度（0..1000）。
  final bool bassEnabled;
  final int bassStrength;

  /// PresetReverb 混响预设（-1 关闭，0..5）。
  final int reverbPreset;

  /// 兼容旧接口：三段增益（现返回全部频段增益）。
  List<int> get gainsDb => bandGains;

  int get bandCount => bandGains.length;

  int gainAt(int band) => band >= 0 && band < bandGains.length ? bandGains[band] : 0;

  bool get reverbEnabled => reverbPreset >= 0;

  /// 频段展示标签：`60 Hz` / `3.6 kHz` / `14 kHz`。
  String bandLabel(int index) {
    final hz = index >= 0 && index < freqs.length ? freqs[index] : 0;
    if (hz <= 0) return '频段 ${index + 1}';
    if (hz >= 1000) {
      final k = hz / 1000;
      final text = k == k.roundToDouble() ? k.toStringAsFixed(0) : k.toStringAsFixed(1);
      return '$text kHz';
    }
    return '$hz Hz';
  }

  EqualizerState copyWith({
    bool? enabled,
    List<int>? bandGains,
    List<int>? freqs,
    EqPreset? preset,
    String? customPresetName,
    bool clearPreset = false,
    bool clearCustomPreset = false,
    List<EqCustomPreset>? customPresets,
    bool? available,
    int? minDb,
    int? maxDb,
    bool? bassEnabled,
    int? bassStrength,
    int? reverbPreset,
  }) {
    return EqualizerState(
      enabled: enabled ?? this.enabled,
      bandGains: bandGains ?? this.bandGains,
      freqs: freqs ?? this.freqs,
      preset: clearPreset ? null : (preset ?? this.preset),
      customPresetName: clearCustomPreset
          ? null
          : (customPresetName ?? this.customPresetName),
      customPresets: customPresets ?? this.customPresets,
      available: available ?? this.available,
      minDb: minDb ?? this.minDb,
      maxDb: maxDb ?? this.maxDb,
      bassEnabled: bassEnabled ?? this.bassEnabled,
      bassStrength: bassStrength ?? this.bassStrength,
      reverbPreset: reverbPreset ?? this.reverbPreset,
    );
  }
}

/// 均衡器 Notifier：读取设备全部频段、应用/保存预设、控制 BassBoost 与 PresetReverb。
class EqualizerNotifier extends Notifier<EqualizerState> {
  EqualizerChannel get _channel => ref.read(equalizerChannelProvider);

  @override
  EqualizerState build() {
    // 不阻塞首帧：异步从原生与设置存储读取当前状态。
    Future.microtask(_safeLoad);
    return const EqualizerState();
  }

  Future<void> _safeLoad() async {
    try {
      await _load();
    } catch (e, st) {
      // 原生通道异常不应让页面崩溃：保持当前只读状态即可。
      debugPrint('Equalizer load failed: $e\n$st');
    }
  }

  Future<void> _load() async {
    final custom = await _loadCustomPresets();
    if (ref.mounted) state = state.copyWith(customPresets: custom);

    final channel = _channel;
    final bandCount = await channel.bandCount();
    if (bandCount <= 0) {
      // 通道不可用（例如桌面上运行测试），保持默认状态。
      return;
    }
    final range = await channel.bandLevelRange();
    final freqs = await channel.centerFreqs();
    final enabled = await channel.isEnabled();
    final gains = <int>[];
    for (var band = 0; band < bandCount; band++) {
      final mb = await channel.bandLevel(band);
      gains.add(_mbToDb(mb).clamp(-12, 12));
    }
    final minDb = _mbToDb(range.min).clamp(-12, 12);
    final maxDb = _mbToDb(range.max).clamp(-12, 12);
    final clamped = [for (final g in gains) g.clamp(minDb, maxDb)];
    final bassOn = await channel.bassEnabled();
    final bass = await channel.bassStrength();
    final reverb = await channel.reverbPreset();
    if (!ref.mounted) return;
    final matched = _matchBuiltin(clamped, bandCount);
    final customMatch = _matchCustom(clamped, custom);
    state = state.copyWith(
      available: true,
      enabled: enabled,
      bandGains: clamped,
      freqs: freqs,
      minDb: minDb,
      maxDb: maxDb,
      preset: matched,
      customPresetName: matched == null ? customMatch : null,
      clearPreset: matched == null,
      clearCustomPreset: matched != null || customMatch == null,
      bassEnabled: bassOn,
      bassStrength: bass.clamp(0, 1000),
      reverbPreset: reverb.clamp(-1, 5),
    );
  }

  Future<List<EqCustomPreset>> _loadCustomPresets() async {
    try {
      final raw = await ref.read(settingsStoreProvider).read(kSettingEqPresets);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final e in decoded) ?EqCustomPreset.fromJson(e)];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _persistCustomPresets(List<EqCustomPreset> presets) async {
    try {
      await ref.read(settingsStoreProvider).write(
            kSettingEqPresets,
            jsonEncode([for (final p in presets) p.toJson()]),
          );
    } catch (_) {
      // 保存失败不影响本次会话使用。
    }
  }

  static int _mbToDb(int mb) => (mb / 100).round();
  static int _dbToMb(int db) => db * 100;

  EqPreset? _matchBuiltin(List<int> gains, int bandCount) {
    for (final p in EqPreset.values) {
      final g = p.gainsForBands(bandCount);
      if (g.length != gains.length) continue;
      var same = true;
      for (var i = 0; i < g.length; i++) {
        if (g[i] != gains[i]) {
          same = false;
          break;
        }
      }
      if (same) return p;
    }
    return null;
  }

  String? _matchCustom(List<int> gains, List<EqCustomPreset> presets) {
    for (final p in presets) {
      if (p.gains.length != gains.length) continue;
      var same = true;
      for (var i = 0; i < p.gains.length; i++) {
        if (p.gains[i] != gains[i]) {
          same = false;
          break;
        }
      }
      if (same) return p.name;
    }
    return null;
  }

  void _applyGainsToState(List<int> gains, {EqPreset? preset, String? customName}) {
    state = state.copyWith(
      bandGains: gains,
      preset: preset,
      customPresetName: customName,
      clearPreset: preset == null,
      clearCustomPreset: customName == null,
    );
  }

  /// 开关均衡器。
  Future<void> setEnabled(bool enabled) async {
    state = state.copyWith(enabled: enabled);
    await _channel.setEnabled(enabled);
  }

  /// 设置指定频段的增益（dB）。
  Future<void> setBandGain(int band, int db) async {
    final count = state.bandGains.length;
    if (band < 0 || band >= count) return;
    final clamped = db.clamp(state.minDb, state.maxDb);
    if (state.bandGains[band] == clamped) return;
    final gains = [...state.bandGains];
    gains[band] = clamped;
    final matched = _matchBuiltin(gains, count);
    final custom = matched == null ? _matchCustom(gains, state.customPresets) : null;
    _applyGainsToState(gains, preset: matched, customName: custom);
    await _channel.setBandLevel(band, _dbToMb(clamped));
  }

  /// 兼容旧接口：按频段下标设置增益。
  Future<void> setGain(int segment, int db) => setBandGain(segment, db);

  /// 应用内置预设：按实际频段数展开并全部写入原生。
  Future<void> applyPreset(EqPreset preset) async {
    final count = state.bandGains.isEmpty ? 3 : state.bandGains.length;
    final gains = [
      for (final g in preset.gainsForBands(count)) g.clamp(state.minDb, state.maxDb),
    ];
    _applyGainsToState(gains, preset: preset);
    if (!state.available) return;
    for (var i = 0; i < gains.length; i++) {
      await _channel.setBandLevel(i, _dbToMb(gains[i]));
    }
  }

  /// 应用已保存的自定义预设。
  Future<void> applyCustomPreset(String name) async {
    EqCustomPreset? target;
    for (final p in state.customPresets) {
      if (p.name == name) {
        target = p;
        break;
      }
    }
    if (target == null) return;
    final count = state.bandGains.length;
    final gains = <int>[];
    for (var i = 0; i < count; i++) {
      final g = i < target.gains.length ? target.gains[i] : 0;
      gains.add(g.clamp(state.minDb, state.maxDb));
    }
    _applyGainsToState(gains, customName: target.name);
    if (!state.available) return;
    for (var i = 0; i < gains.length; i++) {
      await _channel.setBandLevel(i, _dbToMb(gains[i]));
    }
  }

  /// 把当前各频段增益保存为自定义预设（同名覆盖），返回是否保存成功。
  Future<bool> saveCustomPreset(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) return false;
    if (EqPreset.values.any((p) => p.label == name)) return false;
    final preset = EqCustomPreset(
      name: name,
      gains: List.unmodifiable(state.bandGains),
    );
    final next = [
      for (final p in state.customPresets)
        if (p.name != name) p,
      preset,
    ];
    state = state.copyWith(
      customPresets: next,
      customPresetName: name,
      clearPreset: true,
    );
    await _persistCustomPresets(next);
    return true;
  }

  /// 删除自定义预设。
  Future<void> deleteCustomPreset(String name) async {
    final next = [for (final p in state.customPresets) if (p.name != name) p];
    final wasActive = state.customPresetName == name;
    state = state.copyWith(customPresets: next);
    if (wasActive) {
      final matched = _matchBuiltin(state.bandGains, state.bandGains.length);
      state = state.copyWith(
        preset: matched,
        clearPreset: matched == null,
        clearCustomPreset: true,
      );
    }
    await _persistCustomPresets(next);
  }

  /// 开关 BassBoost 低音增强。
  Future<void> setBassEnabled(bool enabled) async {
    state = state.copyWith(bassEnabled: enabled);
    await _channel.setBassEnabled(enabled);
  }

  /// 设置低音增强强度（0..1000）。
  Future<void> setBassStrength(int strength) async {
    final clamped = strength.clamp(0, 1000);
    if (state.bassStrength == clamped) return;
    state = state.copyWith(bassStrength: clamped);
    await _channel.setBassStrength(clamped);
  }

  /// 设置混响预设（-1 关闭，0..5）。
  Future<void> setReverbPreset(int preset) async {
    final clamped = preset.clamp(-1, 5);
    if (state.reverbPreset == clamped) return;
    state = state.copyWith(reverbPreset: clamped);
    await _channel.setReverbPreset(clamped);
  }
}

final equalizerProvider =
    NotifierProvider<EqualizerNotifier, EqualizerState>(EqualizerNotifier.new);
