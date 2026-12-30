import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/track.dart';
import '../../state/player_provider.dart';
import '../pages/now_playing_page.dart';

/// 迷你播放条封面与正在播放页大封面的 Hero 共享 tag。
const String kNowPlayingCoverHeroTag = 'nowPlayingCover';

/// 正在播放页入口（顶层函数，避免各页面重复 import）。
void openNowPlaying(BuildContext context) {
  Navigator.of(context).push(nowPlayingRoute());
}

/// 判断 [a] 与 [b] 是否为同一首曲目（id + path，与播放链路判重口径一致）。
bool isSameTrack(Track? a, Track? b) =>
    a != null && b != null && a.id == b.id && a.path == b.path;

/// 列表点击统一点击逻辑：
/// - 如果点的就是当前正在播放（或已暂停但仍在当前曲目上）的歌曲，
///   只跳转正在播放页，**不重新播放、不改变进度**；
/// - 否则以该列表为队列从 [index] 开始播放并进入正在播放页。
///
/// [openPage] 为 false 时只切换播放不跳页（队列视图内使用由调用方决定）。
Future<void> playOrOpenNowPlaying(
  BuildContext context,
  WidgetRef ref,
  List<Track> queue,
  int index, {
  bool openPage = true,
}) async {
  if (queue.isEmpty) return;
  final safeIndex = index.clamp(0, queue.length - 1);
  final target = queue[safeIndex];
  final current = ref.read(playerProvider).current;
  final same = isSameTrack(current, target);
  if (!same) {
    await ref.read(playerProvider.notifier).playQueue(queue, safeIndex);
  }
  if (openPage && context.mounted) openNowPlaying(context);
}

/// 正在播放页路由：回到标准的整页跳转（`MaterialPageRoute` + 平台默认转场 +
/// 封面 Hero 共享），不再使用之前的自定义淡入/上滑/缩放/遮罩动画。
///
/// 仅额外保留「下滑收起时透出下层页面」的能力：[setInteractiveOpaque]
/// 在下滑手势期间把路由临时切为非不透明，让首页透出并随手势渐显。
Route<void> nowPlayingRoute() => NowPlayingRoute();

class NowPlayingRoute extends MaterialPageRoute<void> {
  NowPlayingRoute() : super(builder: (_) => const NowPlayingPage());

  bool _opaque = true;

  @override
  bool get opaque => _opaque;

  /// 下滑手势开始时传 false（透出下层页面），回弹结束后传 true。
  void setInteractiveOpaque(bool value) {
    if (_opaque == value) return;
    _opaque = value;
    if (isActive) {
      for (final entry in overlayEntries) {
        entry.opaque = value;
      }
    }
  }
}
