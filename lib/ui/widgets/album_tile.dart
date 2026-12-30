import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/repositories/library_scanner.dart';
import '../../domain/models/play_mode.dart';
import '../../domain/models/track.dart';
import '../../state/batch_provider.dart';
import '../../state/player_provider.dart';
import '../../state/settings_provider.dart';
import 'now_playing_route.dart';
import 'track_actions_ui.dart';
import 'track_selection.dart';
import 'track_tile.dart';

/// 专辑网格项 / 详情页的封面：有封面用图片，否则用强调色渐变块 + 首字母。
class AlbumCover extends ConsumerWidget {
  const AlbumCover({
    super.key,
    required this.album,
    required this.artworkKey,
    required this.size,
    this.radius = 12,
  });

  final String album;
  final String artworkKey;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentColorProvider);
    final accentLight = ref.watch(accentLightColorProvider);
    final image = resolveTrackArtwork(artworkKey);
    final initial = album.trim().isEmpty ? '?' : album.trim().characters.first.toUpperCase();
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent.withValues(alpha: 0.9), accentLight.withValues(alpha: 0.6)],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.36,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: image == null
            ? fallback
            : Image(
                image: ResizeImage.resizeIfNeeded((size * 2).round(), (size * 2).round(), image),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

/// 曲目封面（无封面时首字母渐变块）：供迷你播放条 / 正在播放页等复用。
class CoverArtwork extends ConsumerWidget {
  const CoverArtwork({
    super.key,
    required this.artworkKey,
    required this.title,
    required this.size,
    this.radius = 8,
  });

  final String artworkKey;
  final String title;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentColorProvider);
    final accentLight = ref.watch(accentLightColorProvider);
    final image = resolveTrackArtwork(artworkKey);
    final initial = title.trim().isEmpty ? '?' : title.trim().characters.first.toUpperCase();
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent, accentLight],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.4,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: image == null
            ? fallback
            : Image(
                image: ResizeImage.resizeIfNeeded((size * 2).round(), (size * 2).round(), image),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

/// 横向可滚动的专辑卡片列表（歌手详情页用）。
/// [onTapAlbum] 默认由调用方传入（通常是 push [AlbumDetailPage]），避免与专辑详情页循环 import。
class AlbumStrip extends StatelessWidget {
  const AlbumStrip({super.key, required this.albums, required this.onTapAlbum});

  final List<({int id, String name, String artworkKey})> albums;
  final void Function(int albumId, String title) onTapAlbum;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 106,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        itemCount: albums.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final a = albums[i];
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onTapAlbum(a.id, a.name),
            child: SizedBox(
              width: 78,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AlbumCover(album: a.name, artworkKey: a.artworkKey, size: 68, radius: 8),
                  const SizedBox(height: 4),
                  Text(
                    a.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.appColors.textPrimary, fontSize: 11.5),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 统一曲目列表（曲库歌曲 / 最近播放 / 我的歌单详情 / 专辑与歌手详情共用）：
/// 固定行高 [rowExtent] 与 [TrackTile] 高度一致；点击时若为当前正在播放曲目
/// 只进入正在播放页不重播，其余播放该列表；长按进入多选（再长按区间选择）；
/// 选择模式下单击切换勾选；行尾为 `时长 + ⋮`（当前播放曲目显示跳动条）。
class TrackListView extends ConsumerWidget {
  const TrackListView({
    super.key,
    required this.tracks,
    this.queue,
    this.queueIndexFor,
    this.showAlbum = false,
    this.sliver = false,
    this.onRemoveFromPlaylist,
    this.controller,
    this.padding,
    this.footer,
    this.footerExtent = rowExtent,
  });

  final List<Track> tracks;

  /// 实际播放队列（默认等于 [tracks]）；分页/筛选列表可传完整队列。
  final List<Track>? queue;

  /// 把列表下标映射到播放队列下标（默认同下标）。
  final int Function(int index)? queueIndexFor;

  final bool showAlbum;

  /// true 时返回 SliverList，可放进 CustomScrollView（与 sliver 头部组合）。
  final bool sliver;

  /// 我的歌单详情页传入：单曲菜单里额外显示「从我的歌单移除」。
  final Future<void> Function(Track track)? onRemoveFromPlaylist;

  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;

  /// 追加在列表末尾的组件（如曲库分页加载指示）。
  final Widget? footer;
  final double footerExtent;

  /// 与 [TrackTile] 行高保持同步（65）。
  static const double rowExtent = kTrackRowHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(selectionProvider);
    final selecting = selection.isNotEmpty;
    final sel = ref.read(selectionProvider.notifier);
    final playQueue = queue ?? tracks;
    final total = tracks.length + (footer != null ? 1 : 0);

    Widget buildTile(int index) {
      if (index >= tracks.length) {
        return SizedBox(height: footerExtent, child: Center(child: footer));
      }
      final t = tracks[index];
      final selected = selection.contains(t.id);
      final queueIndex = queueIndexFor?.call(index) ?? index;
      final safeQueueIndex = queueIndex < 0 ? index : queueIndex;
      return TrackTile(
        track: t,
        selectionMode: selecting,
        selected: selected,
        onTap: () {
          if (selecting) {
            sel.toggle(t.id);
            return;
          }
          playOrOpenNowPlaying(context, ref, playQueue, safeQueueIndex);
        },
        onLongPress: () => handleTrackLongPress(ref, tracks, t),
        trailing: selecting
            ? null
            : TrackMenuButton(
                track: t,
                queue: playQueue,
                queueIndex: safeQueueIndex,
                showAlbum: showAlbum,
                onRemoveFromPlaylist: onRemoveFromPlaylist,
              ),
      );
    }

    if (sliver) {
      final SliverFixedExtentList list = SliverFixedExtentList(
        itemExtent: rowExtent,
        delegate: SliverChildBuilderDelegate(
          (_, i) => buildTile(i),
          childCount: total,
        ),
      );
      if (padding == null) return list;
      return SliverPadding(padding: padding!, sliver: list);
    }
    return ListView.builder(
      controller: controller,
      padding: padding,
      itemCount: total,
      itemExtent: rowExtent,
      itemBuilder: (_, i) => buildTile(i),
    );
  }
}

/// 播放模式切换按钮：点击循环切换 顺序 -> 列表循环 -> 单曲循环 -> 随机。
class PlayModeButton extends ConsumerWidget {
  const PlayModeButton({super.key, this.compact = false});

  final bool compact;

  static IconData iconOf(PlayMode mode) => switch (mode) {
        PlayMode.order => Icons.repeat,
        PlayMode.loopAll => Icons.repeat_on,
        PlayMode.loopOne => Icons.repeat_one_on,
        PlayMode.shuffle => Icons.shuffle_on_outlined,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(playerProvider.select((s) => s.playMode));
    final accent = ref.watch(accentColorProvider);
    final player = ref.read(playerProvider.notifier);
    final active = mode != PlayMode.order;
    final icon = iconOf(mode);
    if (!compact) {
      return IconButton(
        tooltip: '播放模式：${mode.label}',
        icon: Icon(icon, color: active ? accent : context.appColors.textSecondary),
        onPressed: player.cyclePlayMode,
      );
    }
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: player.cyclePlayMode,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? accent : context.appColors.textSecondary),
            const SizedBox(width: 4),
            Text(
              mode.label,
              style: TextStyle(fontSize: 12, color: active ? accent : context.appColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
