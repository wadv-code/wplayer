import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/track.dart';
import '../../state/batch_provider.dart';

/// 曲目长按：未进入选择模式时轻微触感并选中该项；选择模式下对另一项做区间选择。
void handleTrackLongPress(WidgetRef ref, List<Track> tracks, Track track) {
  final sel = ref.read(selectionProvider.notifier);
  if (ref.read(selectionProvider).isEmpty) {
    HapticFeedback.lightImpact();
    sel.select([track.id]);
  } else {
    sel.rangeToggle(tracks, track.id);
  }
}

/// 选择模式顶栏（详情页用）：关闭 + 已选 N 首 + 全选/取消全选。
PreferredSizeWidget selectionAppBar({
  required BuildContext context,
  required int count,
  required bool allSelected,
  required VoidCallback onClose,
  required VoidCallback onToggleAll,
}) {
  return AppBar(
    backgroundColor: context.appColors.background,
    leading: IconButton(
      tooltip: '取消选择',
      icon: const Icon(Icons.close),
      onPressed: onClose,
    ),
    title: Text(
      '已选 $count 首',
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    ),
    actions: [
      TextButton(
        onPressed: onToggleAll,
        child: Text(allSelected ? '取消全选' : '全选'),
      ),
      const SizedBox(width: 4),
    ],
  );
}

/// 选中行的圆形勾选标记。
class SelectionCheck extends StatelessWidget {
  const SelectionCheck({super.key, required this.selected, required this.color});

  final bool selected;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Icon(
      selected ? Icons.check_circle : Icons.radio_button_unchecked,
      color: selected ? color : context.appColors.textMuted,
      size: 20,
    );
  }
}
