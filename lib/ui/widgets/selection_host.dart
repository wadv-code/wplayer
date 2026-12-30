import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/track.dart';
import '../../state/batch_provider.dart';
import 'track_actions_ui.dart';
import 'track_selection.dart';

/// 详情页多选外壳：顶部切换为「关闭 + 已选 N 首 + 全选/取消全选」，
/// 底部滑入批量操作栏（[BatchActionBar]）；选择模式下返回键先退出选择。
///
/// 页面销毁时清空选择状态，避免把选择带到其他列表。
class SelectionHost extends ConsumerStatefulWidget {
  const SelectionHost({
    super.key,
    required this.tracks,
    required this.appBar,
    required this.body,
    this.onRemoveFromPlaylist,
  });

  /// 当前页面完整曲目列表（全选与批量操作的对象）。
  final List<Track> tracks;

  /// 非选择模式下的顶部栏。
  final PreferredSizeWidget appBar;
  final Widget body;

  /// 我的歌单详情页传入：批量操作栏/更多菜单额外提供「从我的歌单移除」。
  final Future<void> Function(Track track)? onRemoveFromPlaylist;

  @override
  ConsumerState<SelectionHost> createState() => _SelectionHostState();
}

class _SelectionHostState extends ConsumerState<SelectionHost> {
  SelectionNotifier? _selectionNotifier;

  @override
  void dispose() {
    // dispose 中不能直接改 provider（Riverpod 禁止在 widget 生命周期里修改）。
    // 仅在选择仍激活时异步清空，避免正常销毁时多余通知。
    final notifier = _selectionNotifier;
    if (notifier != null && notifier.active) {
      Future.microtask(() => notifier.clear());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _selectionNotifier = ref.read(selectionProvider.notifier);
    final selection = ref.watch(selectionProvider);
    final selecting = selection.isNotEmpty;
    final tracks = widget.tracks;
    final selected = [
      for (final t in tracks)
        if (selection.contains(t.id)) t,
    ];
    final allSelected = tracks.isNotEmpty && tracks.every((t) => selection.contains(t.id));

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && ref.read(selectionProvider).isNotEmpty) {
          ref.read(selectionProvider.notifier).clear();
        }
      },
      child: Scaffold(
        appBar: selecting
            ? selectionAppBar(
                context: context,
                count: selection.length,
                allSelected: allSelected,
                onClose: () => ref.read(selectionProvider.notifier).clear(),
                onToggleAll: () {
                  final sel = ref.read(selectionProvider.notifier);
                  if (allSelected) {
                    sel.clear();
                  } else {
                    sel.selectAll(tracks);
                  }
                },
              )
            : widget.appBar,
        body: widget.body,
        bottomNavigationBar: selecting
            ? BatchActionBar(
                tracks: selected,
                onRemoveFromPlaylist: widget.onRemoveFromPlaylist,
              )
            : null,
      ),
    );
  }
}
