import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 顶部栏清空按钮（播放列表 / 最近播放共用）：仅显示图标，尺寸、间距与配色保持一致。
class TopBarClearButton extends StatelessWidget {
  const TopBarClearButton({
    super.key,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
    this.size = 21,
  });

  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      onPressed: enabled ? onPressed : null,
      icon: Icon(
        Icons.delete_sweep_outlined,
        size: size,
        color: enabled ? context.appColors.textPrimary : context.appColors.textMuted,
      ),
    );
  }
}
