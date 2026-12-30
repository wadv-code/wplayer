import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../state/player_provider.dart';
import '../../state/settings_provider.dart';
import 'now_playing_route.dart';
import 'playing_bars.dart';
import 'top_bar_clear_button.dart';
import 'track_tile.dart';

/// 将播放队列列表滚动到指定下标（通常是当前正在播放曲目）。
///
/// 列表项固定行高 [kTrackRowHeight]；下标无效或控制器未挂载时不滚动。
void scrollQueueToIndex(ScrollController controller, int index) {
  if (index < 0 || !controller.hasClients) return;
  const duration = Duration(milliseconds: 260);
  const curve = Curves.easeOutCubic;
  final offset = index * kTrackRowHeight;
  final max = controller.position.maxScrollExtent;
  if (offset > max + 0.5) {
    // 列表尚未布局到目标项时，先滚到当前末尾触发重排，再滚到目标位置。
    controller.animateTo(max, duration: duration, curve: curve).whenComplete(() {
      if (!controller.hasClients) return;
      final target = offset.clamp(0.0, controller.position.maxScrollExtent).toDouble();
      controller.animateTo(target, duration: duration, curve: curve);
    });
  } else {
    controller.animateTo(offset.clamp(0.0, max).toDouble(), duration: duration, curve: curve);
  }
}

/// 播放队列「定位到正在播放」按钮：队列为空时禁用，点击滚动到当前曲目。
class PlayQueueLocateButton extends ConsumerWidget {
  const PlayQueueLocateButton({
    super.key,
    required this.controller,
    this.size = 19,
  });

  final ScrollController controller;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasQueue = ref.watch(playerProvider.select((s) => s.queue.isNotEmpty));
    final accent = ref.watch(accentColorProvider);
    return IconButton(
      tooltip: '定位到正在播放',
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      onPressed: hasQueue
          ? () {
              final index = ref.read(playerProvider).index;
              scrollQueueToIndex(controller, index);
            }
          : null,
      icon: Icon(
        Icons.my_location_rounded,
        size: size,
        color: hasQueue ? accent : context.appColors.textMuted,
      ),
    );
  }
}

/// 播放队列「清空」按钮：队列为空时禁用，点击弹窗确认后清空播放列表并停止播放。
class PlayQueueClearButton extends ConsumerWidget {
  const PlayQueueClearButton({super.key, this.size = 21});

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasQueue = ref.watch(playerProvider.select((s) => s.queue.isNotEmpty));
    return TopBarClearButton(
      tooltip: '清空播放列表',
      enabled: hasQueue,
      size: size,
      onPressed: () async {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('清空播放列表？'),
            content: const Text('将移除播放列表中的所有歌曲，并停止当前播放。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                style: TextButton.styleFrom(
                  foregroundColor: context.appColors.isDark
                      ? const Color(0xFFE07A7A)
                      : const Color(0xFFB55353),
                ),
                child: const Text('清空'),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        await ref.read(playerProvider.notifier).clearQueue();
      },
    );
  }
}

/// 播放队列列表（首页「播放列表」Tab 与正在播放页队列视图共用）：
/// 长按拖动排序、左滑移除；当前播放曲目显示跳动条。
class PlayQueueList extends ConsumerWidget {
  const PlayQueueList({
    super.key,
    this.controller,
    this.padding = const EdgeInsets.only(bottom: 16),
  });

  final ScrollController? controller;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playerProvider.select((s) => s.queue));
    final index = ref.watch(playerProvider.select((s) => s.index));
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final player = ref.read(playerProvider.notifier);
    final accent = ref.watch(accentColorProvider);
    final isDark = context.appColors.isDark;
    final canSwipeRemove = queue.length > 1;
    final removeBg = isDark ? const Color(0xFF7A2E33) : const Color(0xFFB55353);
    return ReorderableListView.builder(
      scrollController: controller,
      buildDefaultDragHandles: false,
      itemCount: queue.length,
      itemExtent: kTrackRowHeight,
      padding: padding,
      onReorder: (oldIndex, newIndex) => player.reorder(oldIndex, newIndex),
      itemBuilder: (context, i) {
        final track = queue[i];
        final isCurrent = i == index;
        return Dismissible(
          key: ValueKey('${track.id}_${track.path}'),
          direction: canSwipeRemove ? DismissDirection.endToStart : DismissDirection.none,
          onDismissed: (_) => player.removeFromQueue(i),
          background: Container(
            color: removeBg,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('移除', style: TextStyle(color: Colors.white, fontSize: 12.5)),
                SizedBox(width: 4),
                Icon(Icons.delete_outline_rounded, color: Colors.white, size: 18),
              ],
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              height: kTrackRowHeight,
              child: Row(
                children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(Icons.drag_handle, color: context.appColors.textMuted, size: 18),
                    ),
                  ),
                  Expanded(
                    child: TrackTile(
                      track: track,
                      onTap: () => playOrOpenNowPlaying(
                        context,
                        ref,
                        queue,
                        i,
                        openPage: false,
                      ),
                      trailing: isCurrent
                          ? Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: PlayingBarsIndicator(
                                animating: playing,
                                color: accent,
                                width: 18,
                                height: 16,
                              ),
                            )
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
