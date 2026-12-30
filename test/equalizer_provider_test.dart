import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/settings_provider.dart';

/// 假均衡器通道：记录写入，且模拟 5 段均衡器 + BassBoost + PresetReverb。
class FakeEqualizerChannel extends EqualizerChannel {
  FakeEqualizerChannel({
    this.bands = 5,
    this.enabled = false,
    this.range = (min: -1500, max: 1500),
    this.freqs = const [60, 230, 910, 3600, 14000],
    this.bass = false,
    this.bassLevel = 0,
    this.reverb = -1,
  });

  final int bands;
  bool enabled;
  final ({int min, int max}) range;
  final List<int> freqs;
  bool bass;
  int bassLevel;
  int reverb;
  final Map<int, int> levels = {};

  @override
  Future<int> bandCount() async => bands;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<bool> setEnabled(bool value) async {
    enabled = value;
    return true;
  }

  @override
  Future<({int min, int max})> bandLevelRange() async => range;

  @override
  Future<List<int>> centerFreqs() async => freqs;

  @override
  Future<int> bandLevel(int band) async => levels[band] ?? 0;

  @override
  Future<bool> setBandLevel(int band, int levelMb) async {
    levels[band] = levelMb;
    return true;
  }

  @override
  Future<bool> bassEnabled() async => bass;

  @override
  Future<bool> setBassEnabled(bool enabled) async {
    bass = enabled;
    return true;
  }

  @override
  Future<int> bassStrength() async => bassLevel;

  @override
  Future<bool> setBassStrength(int strength) async {
    bassLevel = strength;
    return true;
  }

  @override
  Future<int> reverbPreset() async => reverb;

  @override
  Future<bool> setReverbPreset(int preset) async {
    reverb = preset;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer containerWith(EqualizerChannel channel, {SettingsStore? store}) {
    final c = ProviderContainer(overrides: [
      equalizerChannelProvider.overrideWithValue(channel),
      if (store != null) settingsStoreProvider.overrideWithValue(store),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  Future<EqualizerState> loaded(ProviderContainer c) async {
    c.read(equalizerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return c.read(equalizerProvider);
  }

  test('初始加载：读取原生开关、范围与设备全部频段增益', () async {
    final fake = FakeEqualizerChannel(bands: 5, enabled: true)
      ..levels[0] = 300
      ..levels[2] = -100
      ..levels[4] = 500
      ..bass = true
      ..bassLevel = 400
      ..reverb = 2;
    final state = await loaded(containerWith(fake));

    expect(state.available, isTrue);
    expect(state.enabled, isTrue);
    expect(state.bandGains, [3, 0, -1, 0, 5]);
    expect(state.freqs, [60, 230, 910, 3600, 14000]);
    expect(state.bandLabel(0), '60 Hz');
    expect(state.bandLabel(2), '910 Hz');
    expect(state.bandLabel(3), '3.6 kHz');
    expect(state.bandLabel(4), '14 kHz');
    // 范围 ±1500 毫贝 → ±15 dB，再夹紧到 ±12 dB。
    expect(state.minDb, -12);
    expect(state.maxDb, 12);
    expect(state.preset, isNull);
    expect(state.bassEnabled, isTrue);
    expect(state.bassStrength, 400);
    expect(state.reverbPreset, 2);
  });

  test('通道不可用（bandCount=0）时保持默认值', () async {
    final fake = FakeEqualizerChannel(bands: 0);
    final state = await loaded(containerWith(fake));
    expect(state.available, isFalse);
    expect(state.enabled, isFalse);
    expect(state.bandGains, [0, 0, 0]);
  });

  test('setEnabled 写原生并更新状态', () async {
    final fake = FakeEqualizerChannel(bands: 5);
    final c = containerWith(fake);
    await loaded(c);

    await c.read(equalizerProvider.notifier).setEnabled(true);
    expect(fake.enabled, isTrue);
    expect(c.read(equalizerProvider).enabled, isTrue);
  });

  test('setBandGain 写入对应原生频段并夹紧范围/匹配预设', () async {
    final fake = FakeEqualizerChannel(bands: 5);
    final c = containerWith(fake);
    await loaded(c);
    final notifier = c.read(equalizerProvider.notifier);

    await notifier.setBandGain(0, 4);
    await notifier.setBandGain(1, -2);
    await notifier.setBandGain(2, 99);
    expect(fake.levels[0], 400);
    expect(fake.levels[1], -200);
    expect(fake.levels[2], 1200);
    final state = c.read(equalizerProvider);
    expect(state.bandGains, [4, -2, 12, 0, 0]);
    expect(state.preset, isNull);
  });

  test('applyPreset 按频段数展开三点曲线并全部写入原生', () async {
    final fake = FakeEqualizerChannel(bands: 5);
    final c = containerWith(fake);
    await loaded(c);
    final notifier = c.read(equalizerProvider.notifier);

    await notifier.applyPreset(EqPreset.rock);
    expect(fake.levels, {0: 400, 1: 300, 2: 100, 3: 200, 4: 300});
    expect(c.read(equalizerProvider).bandGains, [4, 3, 1, 2, 3]);
    expect(c.read(equalizerProvider).preset, EqPreset.rock);

    await notifier.applyPreset(EqPreset.vocal);
    // 0/3/1 展开到 5 段 → [0, 2, 3, 2, 1]（插值 1.5 四舍五入为 2）。
    expect(fake.levels, {0: 0, 1: 200, 2: 300, 3: 200, 4: 100});
    expect(c.read(equalizerProvider).preset, EqPreset.vocal);

    await notifier.applyPreset(EqPreset.flat);
    expect(c.read(equalizerProvider).bandGains, [0, 0, 0, 0, 0]);
    expect(c.read(equalizerProvider).preset, EqPreset.flat);
  });

  test('手动调到与预设相同的数值时自动匹配预设', () async {
    final fake = FakeEqualizerChannel(bands: 5);
    final c = containerWith(fake);
    await loaded(c);
    final notifier = c.read(equalizerProvider.notifier);

    await notifier.setBandGain(0, 4);
    await notifier.setBandGain(1, 3);
    await notifier.setBandGain(2, 1);
    await notifier.setBandGain(3, 2);
    await notifier.setBandGain(4, 3);
    expect(c.read(equalizerProvider).preset, EqPreset.rock);
  });

  test('自定义预设：保存、匹配、应用与删除（并持久化）', () async {
    final fake = FakeEqualizerChannel(bands: 5);
    final store = MemorySettingsStore();
    final c = containerWith(fake, store: store);
    await loaded(c);
    final notifier = c.read(equalizerProvider.notifier);

    await notifier.setBandGain(0, 5);
    await notifier.setBandGain(1, -3);
    final ok = await notifier.saveCustomPreset('通勤');
    expect(ok, isTrue);
    var state = c.read(equalizerProvider);
    expect(state.customPresets.map((p) => p.name), ['通勤']);
    expect(state.customPresetName, '通勤');
    expect(store.values[kSettingEqPresets], contains('通勤'));

    // 与内置预设重名 / 空名拒绝保存。
    expect(await notifier.saveCustomPreset('摇滚'), isFalse);
    expect(await notifier.saveCustomPreset('  '), isFalse);

    await notifier.applyPreset(EqPreset.flat);
    state = c.read(equalizerProvider);
    expect(state.preset, EqPreset.flat);
    expect(state.customPresetName, isNull);

    await notifier.applyCustomPreset('通勤');
    state = c.read(equalizerProvider);
    expect(state.bandGains, [5, -3, 0, 0, 0]);
    expect(state.customPresetName, '通勤');
    expect(state.preset, isNull);
    expect(fake.levels[0], 500);
    expect(fake.levels[1], -300);

    await notifier.deleteCustomPreset('通勤');
    state = c.read(equalizerProvider);
    expect(state.customPresets, isEmpty);
    expect(state.customPresetName, isNull);
    expect(store.values[kSettingEqPresets], '[]');
  });

  test('BassBoost 与 PresetReverb 写入原生并夹紧范围', () async {
    final fake = FakeEqualizerChannel(bands: 5);
    final c = containerWith(fake);
    await loaded(c);
    final notifier = c.read(equalizerProvider.notifier);

    await notifier.setBassEnabled(true);
    await notifier.setBassStrength(650);
    expect(fake.bass, isTrue);
    expect(fake.bassLevel, 650);
    await notifier.setBassStrength(9999);
    expect(fake.bassLevel, 1000);
    await notifier.setBassEnabled(false);
    expect(fake.bass, isFalse);

    await notifier.setReverbPreset(3);
    expect(fake.reverb, 3);
    expect(c.read(equalizerProvider).reverbEnabled, isTrue);
    await notifier.setReverbPreset(99);
    expect(fake.reverb, 5);
    await notifier.setReverbPreset(-1);
    expect(fake.reverb, -1);
    expect(c.read(equalizerProvider).reverbEnabled, isFalse);
  });

  test('EqPreset.gainsForBands 展开规则', () {
    expect(EqPreset.rock.gainsForBands(3), [4, 1, 3]);
    expect(EqPreset.rock.gainsForBands(5), [4, 3, 1, 2, 3]);
    expect(EqPreset.rock.gainsForBands(1), [4]);
    expect(EqPreset.flat.gainsForBands(0), isEmpty);
  });
}
