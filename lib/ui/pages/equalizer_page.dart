import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../state/equalizer_provider.dart';
import '../../state/settings_provider.dart';
import '../widgets/brand_logo.dart';
import '../widgets/common_dialogs.dart';

/// 均衡器页（深色紧凑风格 · B 档）：
/// 总开关 + 内置/自定义预设 + 设备全部频段滑块 + BassBoost 低音增强 + PresetReverb 混响。
///
/// 基于系统 AudioFx（不改播放链路、零新包）；不可用/异常时仍可浏览，原生写入静默降级。
class EqualizerPage extends ConsumerStatefulWidget {
  const EqualizerPage({super.key});

  @override
  ConsumerState<EqualizerPage> createState() => _EqualizerPageState();
}

class _EqualizerPageState extends ConsumerState<EqualizerPage> {
  static String _fmtDb(int db) => db > 0 ? '+$db dB' : '$db dB';

  @override
  Widget build(BuildContext context) {
    final eq = ref.watch(equalizerProvider);
    final notifier = ref.read(equalizerProvider.notifier);
    final accent = ref.watch(accentColorProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('均衡器'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Switch(
              value: eq.enabled,
              onChanged: eq.available ? notifier.setEnabled : null,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 20),
        children: [
          if (!eq.available)
            Padding(
              padding: EdgeInsets.fromLTRB(8, 4, 8, 10),
              child: Column(
                children: [
                  BrandLogo(size: 58),
                  SizedBox(height: 8),
                  Text(
                    '均衡器暂不可用',
                    style: TextStyle(
                      color: context.appColors.textPrimary,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    '当前设备不支持系统均衡器，或运行在桌面/测试环境。在 Android 设备上会自动使用系统 AudioFx 的全部频段。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5, height: 1.45),
                  ),
                ],
              ),
            ),
          // ------------------------------------------------------------------
          // 总开关
          // ------------------------------------------------------------------
          _EqCard(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.equalizer_rounded,
                    size: 20,
                    color: eq.enabled ? accent : context.appColors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '均衡器',
                          style: TextStyle(
                            color: context.appColors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          eq.available
                              ? (eq.enabled ? '已开启 · 拖动滑块调整各频段' : '已关闭 · 开启后生效')
                              : '设备通道不可用',
                          style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: eq.enabled,
                    onChanged: eq.available ? notifier.setEnabled : null,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),

          // ------------------------------------------------------------------
          // 内置预设
          // ------------------------------------------------------------------
          const _SectionTitle('预设'),
          _EqCard(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in EqPreset.values)
                        ChoiceChip(
                          label: Text(p.label),
                          selected: eq.preset == p,
                          selectedColor: accent.withValues(alpha: 0.28),
                          onSelected: (_) => notifier.applyPreset(p),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        '自定义',
                        style: TextStyle(
                          color: context.appColors.textSecondary,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () => _saveCustomPreset(context, notifier, eq),
                        icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                        label: const Text('保存当前'),
                      ),
                    ],
                  ),
                  if (eq.customPresets.isEmpty)
                    Padding(
                      padding: EdgeInsets.fromLTRB(4, 2, 4, 2),
                      child: Text(
                        '把当前各频段增益保存为自定义预设，下次可一键套用。',
                        style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in eq.customPresets)
                          InputChip(
                            label: Text(p.name),
                            selected: eq.customPresetName == p.name,
                            selectedColor: accent.withValues(alpha: 0.28),
                            onSelected: (_) => notifier.applyCustomPreset(p.name),
                            onDeleted: () => notifier.deleteCustomPreset(p.name),
                            deleteButtonTooltipMessage: '删除预设',
                            deleteIcon: const Icon(Icons.close, size: 15),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),

          // ------------------------------------------------------------------
          // 频段滑块
          // ------------------------------------------------------------------
          _SectionTitle(eq.freqs.isEmpty ? '频段' : '频段（${eq.bandGains.length} 段）'),
          _EqCard(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
              child: Column(
                children: [
                  for (var i = 0; i < eq.bandGains.length; i++)
                    _BandSlider(
                      label: eq.bandLabel(i),
                      value: eq.bandGains[i],
                      min: eq.minDb,
                      max: eq.maxDb,
                      valueLabel: _fmtDb(eq.bandGains[i]),
                      accent: accent,
                      enabled: eq.available,
                      onChanged: (v) => notifier.setBandGain(i, v),
                    ),
                  if (eq.freqs.isEmpty && eq.bandGains.length == 3)
                    Padding(
                      padding: EdgeInsets.fromLTRB(8, 2, 8, 2),
                      child: Text(
                        '未能读取设备频段，当前展示三段默认值；在 Android 设备上会显示系统均衡器的全部频段。',
                        style: TextStyle(color: context.appColors.textMuted, fontSize: 11, height: 1.4),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),

          // ------------------------------------------------------------------
          // 低音增强
          // ------------------------------------------------------------------
          const _SectionTitle('低音增强（BassBoost）'),
          _EqCard(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 6, 6),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(Icons.speaker_rounded, color: context.appColors.textSecondary, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '低音增强',
                          style: TextStyle(color: context.appColors.textPrimary, fontSize: 13.5),
                        ),
                      ),
                      Switch(
                        value: eq.bassEnabled,
                        onChanged: eq.available ? notifier.setBassEnabled : null,
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Text(
                        '强度',
                        style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5),
                      ),
                      Expanded(
                        child: Slider(
                          value: eq.bassStrength.clamp(0, 1000).toDouble(),
                          min: 0,
                          max: 1000,
                          divisions: 20,
                          onChanged: eq.available && eq.bassEnabled
                              ? (v) => notifier.setBassStrength(v.round())
                              : null,
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${eq.bassStrength}',
                          textAlign: TextAlign.right,
                          style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),

          // ------------------------------------------------------------------
          // 混响
          // ------------------------------------------------------------------
          const _SectionTitle('混响（PresetReverb）'),
          _EqCard(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final opt in ReverbOption.values)
                    ChoiceChip(
                      label: Text(opt.label),
                      selected: eq.reverbPreset == opt.value,
                      selectedColor: accent.withValues(alpha: 0.28),
                      onSelected: eq.available
                          ? (_) => notifier.setReverbPreset(opt.value)
                          : null,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _saveCustomPreset(
    BuildContext context,
    EqualizerNotifier notifier,
    EqualizerState eq,
  ) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _SavePresetDialog(initial: eq.customPresetName ?? ''),
    );
    if (name == null || !context.mounted) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      showAppSnack(context, '请输入预设名称');
      return;
    }
    if (EqPreset.values.any((p) => p.label == trimmed)) {
      showAppSnack(context, '预设名称与内置预设重复');
      return;
    }
    final ok = await notifier.saveCustomPreset(trimmed);
    if (ok && context.mounted) {
      showAppSnack(context, '已保存预设「$trimmed」');
    }
  }
}

/// 保存自定义预设名称的弹窗：由 State 持有 TextEditingController，
/// 确保在关闭动画结束后再释放，避免“controller used after disposed”。
class _SavePresetDialog extends StatefulWidget {
  const _SavePresetDialog({required this.initial});

  final String initial;

  @override
  State<_SavePresetDialog> createState() => _SavePresetDialogState();
}

class _SavePresetDialogState extends State<_SavePresetDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.appColors.surface,
      title: Text('保存自定义预设', style: TextStyle(color: context.appColors.textPrimary)),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          hintText: '预设名称（如：通勤）',
          hintStyle: TextStyle(color: context.appColors.textMuted),
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _EqCard extends StatelessWidget {
  const _EqCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.appColors.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.appColors.divider.withValues(alpha: 0.6)),
        ),
        child: child,
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      child: Text(
        title,
        style: TextStyle(
          color: context.appColors.textSecondary,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _BandSlider extends StatelessWidget {
  const _BandSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.valueLabel,
    required this.accent,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final String valueLabel;
  final Color accent;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 0),
      child: Row(
        children: [
          SizedBox(
            width: 50,
            child: Text(
              label,
              style: TextStyle(
                color: enabled ? context.appColors.textPrimary : context.appColors.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              ),
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min.toDouble(),
                max: max.toDouble(),
                divisions: (max - min).clamp(1, 48),
                activeColor: accent,
                onChanged: enabled ? (v) => onChanged(v.round()) : null,
              ),
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(
              valueLabel,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: value == 0 ? context.appColors.textMuted : accent,
                fontSize: 11.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
