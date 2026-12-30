import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme/app_theme.dart';
import '../../data/repositories/library_scanner.dart' show resolveTrackArtwork;
import '../../domain/models/track.dart';
import '../../state/player_provider.dart';
import '../../state/settings_provider.dart';
import 'artwork_tint.dart';
import 'brand_logo.dart';
import 'now_playing_route.dart';

/// 一体化底部 Dock（深色紧凑风格）：悬浮圆角卡片，内含迷你播放条 + 4 Tab 导航。
///
/// - 未播放时只显示导航；
/// - 播放时迷你条显示小封面、标题/副标题、播放暂停、下一首，底部细进度线位于歌曲行与底部导航之间；
/// - Dock 表面为不透明深色，并根据封面主色微着色（无封面保持中性表面）。
class AppDock extends ConsumerWidget {
  const AppDock({
    super.key,
    required this.selectedIndex,
    required this.onSelectTab,
    this.onOpen,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelectTab;
  final VoidCallback? onOpen;

  static const List<String> tabLabels = ['曲库', '我的歌单', '播放列表', '最近播放', '设置'];

  static const List<String> _icons = [
    'assets/icons/nav_library.svg',
    'assets/icons/nav_heart.svg',
    'assets/icons/nav_playlist.svg',
    'assets/icons/nav_history.svg',
    'assets/icons/nav_settings.svg',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentColorProvider);
    final current = ref.watch(currentTrackProvider);
    Color? tint;
    if (current != null && current.hasArtwork) {
      tint = ref.watch(artworkTintProvider(current.artworkKey)).value;
    }
    final base = context.appColors.surface;
    final surface = tint == null
        ? base
        : Color.alphaBlend(tint.withValues(alpha: 0.16), base);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Material(
        color: surface,
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: context.appColors.divider.withValues(alpha: 0.7)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MiniPlayer(onOpen: onOpen),
              if (current != null)
                Divider(
            height: 1,
            thickness: 0.5,
            color: context.appColors.divider,
          ),
              SizedBox(
                height: 46,
                child: Row(
                  children: [
                    for (var i = 0; i < tabLabels.length; i++)
                      Expanded(
                        child: _DockTab(
                          label: tabLabels[i],
                          iconAsset: _icons[i],
                          selected: i == selectedIndex,
                          accent: accent,
                          onTap: () => onSelectTab(i),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockTab extends StatelessWidget {
  const _DockTab({
    required this.label,
    required this.iconAsset,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final String iconAsset;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? accent : context.appColors.textSecondary;
    // 深色紧凑风格：底部导航只显示大图标，不显示文字标签；
    // 通过 Tooltip/Semantics 保留无障碍与测试可定位性。
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: SvgPicture.asset(
              iconAsset,
              width: 30,
              height: 30,
              colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
    );
  }
}

/// 迷你播放条：小封面 + 标题/副标题 + 播放暂停/下一首，底部细进度线（位于歌曲行与导航栏之间）。
///
/// 整条点击进入正在播放页；左右滑动切歌（左滑下一首、右滑上一首）。
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key, this.onOpen});

  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(currentTrackProvider);
    if (current == null) return const SizedBox.shrink();
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final accent = ref.watch(accentColorProvider);
    final player = ref.read(playerProvider.notifier);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpen,
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v < -250) {
          player.next();
        } else if (v > 250) {
          player.previous();
        }
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 56,
            child: Row(
              children: [
                const SizedBox(width: 8),
                Hero(
                  tag: kNowPlayingCoverHeroTag,
                  child: _Cover(track: current),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        current.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.appColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        current.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.appColors.textSecondary,
                          fontSize: 10.5,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: playing ? '暂停' : '播放',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 46, height: 46),
                  icon: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: context.appColors.textPrimary,
                    size: 32,
                  ),
                  onPressed: player.toggle,
                ),
                const SizedBox(width: 10),
                IconButton(
                  tooltip: '下一首',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 46, height: 46),
                  icon: Icon(
                    Icons.skip_next_rounded,
                    color: context.appColors.textPrimary,
                    size: 29,
                  ),
                  onPressed: player.next,
                ),
                const SizedBox(width: 6),
              ],
            ),
          ),
          // 底部细进度线：位于歌曲信息行与底部导航栏之间。
          // 单独 select 订阅进度，避免整条迷你播放条随进度每秒重建。
          _MiniProgressLine(accent: accent, fallbackMs: current.durationMs),
        ],
      ),
    );
  }
}

/// 迷你条底部细进度线（自订阅 position/duration，独立重建）。
class _MiniProgressLine extends ConsumerWidget {
  const _MiniProgressLine({required this.accent, required this.fallbackMs});

  final Color accent;
  final int fallbackMs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playerProvider.select((s) => s.position));
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    final totalMs = duration.inMilliseconds > 0 ? duration.inMilliseconds : fallbackMs;
    final progress = totalMs <= 0
        ? 0.0
        : (position.inMilliseconds / totalMs).clamp(0.0, 1.0).toDouble();
    return SizedBox(
      height: 2,
      child: LinearProgressIndicator(
        value: progress,
        minHeight: 2,
        backgroundColor: context.appColors.surfaceHigh,
        valueColor: AlwaysStoppedAnimation<Color>(accent),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.track});

  final Track track;

  bool get hasArtwork => track.hasArtwork;

  @override
  Widget build(BuildContext context) {
    // 统一走 resolveTrackArtwork：同时支持内嵌封面缓存文件路径与
    // MediaStore 的 content:// 专辑封面 URI；文件缺失/读取失败回退首字母占位。
    final image = hasArtwork ? resolveTrackArtwork(track.artworkKey) : null;
    if (image != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 36,
          height: 36,
          color: context.appColors.accent.withValues(alpha: 0.18),
          child: Image(
            image: ResizeImage.resizeIfNeeded(72, 72, image),
            width: 36,
            height: 36,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _InitialCover(title: track.title),
          ),
        ),
      );
    }
    // 无封面：使用品牌 mark（透明底青蓝渐变）替代默认音符/首字母占位。
    return const BrandMark(size: 36);
  }
}

class _InitialCover extends StatelessWidget {
  const _InitialCover({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final initial = title.isEmpty ? '?' : title.characters.first.toUpperCase();
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: context.appColors.accent.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: context.appColors.textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: 13,
        ),
      ),
    );
  }
}
