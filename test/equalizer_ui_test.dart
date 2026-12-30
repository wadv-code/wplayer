import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/services/equalizer/equalizer_channel.dart';
import 'package:wplayer/state/equalizer_provider.dart';
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/ui/pages/equalizer_page.dart';

class _FakeEq extends EqualizerChannel {
  _FakeEq({this.bands = 5});

  final int bands;
  bool enabled = false;
  bool bass = false;
  int bassLevel = 0;
  int reverb = -1;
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
  Future<({int min, int max})> bandLevelRange() async => (min: -1500, max: 1500);

  @override
  Future<List<int>> centerFreqs() async =>
      bands > 0 ? const [60, 230, 910, 3600, 14000] : const [];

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

  Widget app(_FakeEq eq, MemorySettingsStore store) => ProviderScope(
        overrides: [
          equalizerChannelProvider.overrideWithValue(eq),
          settingsStoreProvider.overrideWithValue(store),
        ],
        child: const MaterialApp(home: EqualizerPage()),
      );

  group('均衡器 B 档 UI', () {
    testWidgets('展示全部 5 段频段；应用内置预设；保存/套用/删除自定义预设', (tester) async {
      final eq = _FakeEq();
      final store = MemorySettingsStore();
      await tester.pumpWidget(app(eq, store));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(EqualizerPage)));

      expect(find.text('频段（5 段）'), findsOneWidget);
      for (final label in ['60 Hz', '230 Hz', '910 Hz', '3.6 kHz', '14 kHz']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('均衡器暂不可用'), findsNothing);

      // 应用内置预设「摇滚」：写入设备各频段。
      await tester.tap(find.text('摇滚'));
      await tester.pumpAndSettle();
      expect(container.read(equalizerProvider).preset, EqPreset.rock);
      expect(eq.levels, isNotEmpty);
      expect(eq.levels[0], 400);

      // 保存当前为自定义预设。
      await tester.tap(find.text('保存当前'));
      await tester.pumpAndSettle();
      expect(find.text('保存自定义预设'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '通勤');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('已保存预设「通勤」'), findsOneWidget);
      expect(find.text('通勤'), findsOneWidget);
      expect(store.values[kSettingEqPresets], contains('通勤'));
      expect(container.read(equalizerProvider).customPresets.map((p) => p.name), ['通勤']);

      // 切换其它内置预设后点击自定义预设可重新套用。
      await tester.tap(find.text('平坦'));
      await tester.pumpAndSettle();
      expect(container.read(equalizerProvider).preset, EqPreset.flat);
      await tester.tap(find.widgetWithText(InputChip, '通勤'));
      await tester.pumpAndSettle();
      expect(container.read(equalizerProvider).customPresetName, '通勤');

      // 删除自定义预设。
      await tester.tap(find.byTooltip('删除预设'));
      await tester.pumpAndSettle();
      expect(find.text('通勤'), findsNothing);
      expect(container.read(equalizerProvider).customPresets, isEmpty);
      expect(store.values[kSettingEqPresets], isNot(contains('通勤')));
    });

    testWidgets('BassBoost 低音增强开关/强度与 PresetReverb 混响选择', (tester) async {
      final eq = _FakeEq();
      final store = MemorySettingsStore();
      await tester.pumpWidget(app(eq, store));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(EqualizerPage)));

      // 低音增强开关。
      await tester.scrollUntilVisible(
        find.text('低音增强'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final bassSwitchRow = find.ancestor(of: find.text('低音增强'), matching: find.byType(Row));
      final bassSwitch = find.descendant(of: bassSwitchRow, matching: find.byType(Switch));
      expect(bassSwitch, findsOneWidget);
      await tester.tap(bassSwitch);
      await tester.pumpAndSettle();
      expect(eq.bass, isTrue);
      expect(container.read(equalizerProvider).bassEnabled, isTrue);

      // 强度滑块（最后一个 Slider）。
      final bassSlider = find.byType(Slider).last;
      await tester.ensureVisible(bassSlider);
      await tester.pumpAndSettle();
      await tester.drag(bassSlider, const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(eq.bassLevel, greaterThan(0));
      expect(container.read(equalizerProvider).bassStrength, eq.bassLevel);

      // 关闭低音增强。
      await tester.tap(bassSwitch);
      await tester.pumpAndSettle();
      expect(eq.bass, isFalse);

      // 混响：选择中房间 → 写入 1；关闭 → -1。
      await tester.scrollUntilVisible(
        find.text('中房间'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('混响（PresetReverb）'), findsOneWidget);
      await tester.tap(find.text('中房间'));
      await tester.pumpAndSettle();
      expect(eq.reverb, 1);
      expect(container.read(equalizerProvider).reverbPreset, 1);
      expect(container.read(equalizerProvider).reverbEnabled, isTrue);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(eq.reverb, -1);
      expect(container.read(equalizerProvider).reverbEnabled, isFalse);
    });

    testWidgets('设备频段不可用时回退展示 3 段默认值并禁用交互', (tester) async {
      final eq = _FakeEq(bands: 0);
      final store = MemorySettingsStore();
      await tester.pumpWidget(app(eq, store));
      await tester.pumpAndSettle();

      expect(find.text('均衡器暂不可用'), findsOneWidget);
      expect(find.text('设备通道不可用'), findsOneWidget);
      expect(find.text('频段'), findsOneWidget);
      for (final label in ['频段 1', '频段 2', '频段 3']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await tester.scrollUntilVisible(
        find.textContaining('三段默认值'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('三段默认值'), findsOneWidget);

      final switches = tester.widgetList<Switch>(find.byType(Switch));
      expect(switches, isNotEmpty);
      expect(switches.every((s) => s.onChanged == null), isTrue);

      // 混响选项禁用：点击不写入通道。
      await tester.scrollUntilVisible(
        find.text('小房间'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('小房间'));
      await tester.pumpAndSettle();
      expect(eq.reverb, -1);
    });
  });
}
