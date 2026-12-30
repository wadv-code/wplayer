import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/lyrics.dart';
import '../../domain/models/track.dart';
import '../../services/files/file_actions.dart';
import '../../state/batch_provider.dart';
import '../../state/file_actions_provider.dart';
import '../../state/library_provider.dart';
import '../../state/lyrics_provider.dart';
import '../../state/player_provider.dart';
import '../../state/playlist_provider.dart';
import '../../state/settings_provider.dart';
import '../../state/track_actions.dart';
import '../pages/album_detail_page.dart';
import '../pages/artist_detail_page.dart';
import 'album_tile.dart';
import 'common_dialogs.dart';
import 'now_playing_route.dart';
import 'playing_bars.dart';
import 'track_info_sheet.dart';
import 'track_tile.dart';

/// 危险操作（删除）统一用的红色。
const Color kDangerColor = Color(0xFFEF5350);

void _closeThen(BuildContext sheetContext, BuildContext root, void Function() action) {
  Navigator.of(sheetContext).pop();
  Future<void>.delayed(Duration.zero, () {
    if (root.mounted) action();
  });
}

String _fmtMs(int ms) => TrackTile.formatDuration(ms);

Track _freshTrack(WidgetRef ref, Track fallback) {
  final all = ref.watch(libraryProvider).value;
  if (all == null) return fallback;
  for (final t in all) {
    if (t.id == fallback.id && t.id > 0) return t;
  }
  return fallback;
}

bool _allLiked(List<Track> tracks) => tracks.isNotEmpty && tracks.every((t) => t.liked);

// ---------------------------------------------------------------------------
// 单曲底部菜单
// ---------------------------------------------------------------------------

/// 单曲 ⋮ 菜单：播放 / 下一首播放 / 加入队列 / 加入我的歌单 / 喜欢 / 评分 / 书签 /
/// 分享 / 歌曲信息 / 歌词（有则显示）/ 跳到专辑 / 跳到歌手 / 删除。
///
/// [queue] 与 [queueIndex] 可选：提供时“播放”会从所在列表起播；否则单曲起播。
/// [onRemoveFromPlaylist] 在我的歌单详情页传入时额外显示“从我的歌单移除”。
Future<void> showTrackMenu(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  List<Track>? queue,
  int? queueIndex,
  Future<void> Function(Track track)? onRemoveFromPlaylist,
}) async {
  final pageContext = context;
  final pageRef = ref;
  // 先检查歌词是否存在（同名 .lrc / 内嵌），有才在菜单显示“歌词”项。
  bool hasLyrics = track.hasLyrics;
  if (!hasLyrics) {
    try {
      final res = await ref.read(lyricsLoaderProvider).load(path: track.path, embeddedLyrics: track.lyrics);
      hasLyrics = res.hasLyrics;
    } catch (_) {
      hasLyrics = false;
    }
  }
  if (!pageContext.mounted) return;
  await showModalBottomSheet<void>(
    context: pageContext,
    isScrollControlled: true,
    backgroundColor: context.appColors.surface,
    shape: sheetShape(),
    builder: (sheetContext) => _TrackMenuSheet(
      track: track,
      pageContext: pageContext,
      pageRef: pageRef,
      hasLyrics: hasLyrics,
      queue: queue,
      queueIndex: queueIndex,
      onRemoveFromPlaylist: onRemoveFromPlaylist,
    ),
  );
}

class _TrackMenuSheet extends ConsumerWidget {
  const _TrackMenuSheet({
    required this.track,
    required this.pageContext,
    required this.pageRef,
    required this.hasLyrics,
    this.queue,
    this.queueIndex,
    this.onRemoveFromPlaylist,
  });

  final Track track;
  final BuildContext pageContext;
  final WidgetRef pageRef;
  final bool hasLyrics;
  final List<Track>? queue;
  final int? queueIndex;
  final Future<void> Function(Track track)? onRemoveFromPlaylist;

  Future<void> _play() async {
    final player = pageRef.read(playerProvider.notifier);
    final q = queue;
    if (q != null && q.isNotEmpty) {
      final idx = queueIndex ?? q.indexWhere((t) => t.id == track.id);
      await player.playQueue(q, idx < 0 ? 0 : idx);
    } else {
      await player.playQueue([track], 0);
    }
    if (pageContext.mounted) openNowPlaying(pageContext);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = _freshTrack(ref, track);
    final accent = ref.watch(accentColorProvider);
    final liked = latest.liked;
    final rating = latest.rating;
    final hasBookmark = latest.hasBookmark;
    final single = track;

    Widget item({
      required IconData icon,
      required String label,
      String? subtitle,
      Color? color,
      VoidCallback? onTap,
    }) {
      return ListTile(
        dense: true,
        leading: Icon(icon, color: color ?? context.appColors.textSecondary, size: 20),
        title: Text(label, style: TextStyle(color: color ?? context.appColors.textPrimary, fontSize: 13.5)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle, style: TextStyle(color: context.appColors.textMuted, fontSize: 11)),
        onTap: onTap,
      );
    }

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              title: '歌曲菜单',
              trailing: IconButton(
                tooltip: '关闭',
                icon: Icon(Icons.close, color: context.appColors.textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  CoverArtwork(artworkKey: latest.artworkKey, title: latest.title, size: 36, radius: 7),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          latest.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.appColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          latest.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    item(
                      icon: Icons.play_arrow_rounded,
                      label: '播放',
                      onTap: () => _closeThen(context, pageContext, _play),
                    ),
                    item(
                      icon: Icons.skip_next_rounded,
                      label: '下一首播放',
                      onTap: () => _closeThen(context, pageContext, () async {
                        await pageRef.read(playerProvider.notifier).playNext(latest);
                        if (pageContext.mounted) showAppSnack(pageContext, '已设为下一首播放');
                      }),
                    ),
                    item(
                      icon: Icons.queue_music,
                      label: '加入队列',
                      onTap: () => _closeThen(context, pageContext, () async {
                        final added = await pageRef.read(playerProvider.notifier).addToQueue([latest]);
                        if (pageContext.mounted) {
                          showAppSnack(pageContext, added > 0 ? '已加入队列' : '已在播放队列中');
                        }
                      }),
                    ),
                    item(
                      icon: Icons.playlist_add,
                      label: '加入我的歌单',
                      onTap: () => _closeThen(context, pageContext, () {
                        showAddToPlaylistsSheet(pageContext, pageRef, [latest]);
                      }),
                    ),
                    item(
                      icon: liked ? Icons.favorite : Icons.favorite_border,
                      label: liked ? '取消喜欢' : '喜欢',
                      color: liked ? kDangerColor : null,
                      onTap: () => _closeThen(context, pageContext, () async {
                        final target = await pageRef.read(trackActionsProvider).toggleLiked(pageRef, [latest]);
                        if (pageContext.mounted) showAppSnack(pageContext, target ? '已喜欢' : '已取消喜欢');
                      }),
                    ),
                    item(
                      icon: rating > 0 ? Icons.star_rounded : Icons.star_border_rounded,
                      label: '评分',
                      subtitle: rating > 0 ? '${'★' * rating}${'☆' * (5 - rating)}' : '未评分',
                      color: rating > 0 ? const Color(0xFFFFC107) : null,
                      onTap: () => _closeThen(context, pageContext, () {
                        showRatingDialog(pageContext, pageRef, [latest]);
                      }),
                    ),
                    item(
                      icon: hasBookmark ? Icons.bookmark : Icons.bookmark_border,
                      label: '书签',
                      subtitle: hasBookmark ? '已保存 ${_fmtMs(latest.bookmarkMs)} · 点击续播' : '保存播放进度',
                      color: hasBookmark ? accent : null,
                      onTap: () => _closeThen(context, pageContext, () {
                        showBookmarkSheet(pageContext, pageRef, [latest], queue: queue, queueIndex: queueIndex);
                      }),
                    ),
                    item(
                      icon: Icons.share_outlined,
                      label: '分享',
                      onTap: () => _closeThen(context, pageContext, () => shareTracks(pageContext, pageRef, [latest])),
                    ),
                    const Divider(height: 1),
                    item(
                      icon: Icons.info_outline,
                      label: '歌曲信息',
                      onTap: () => _closeThen(context, pageContext, () => showTrackInfoSheet(pageContext, latest)),
                    ),
                    if (hasLyrics)
                      item(
                        icon: Icons.lyrics_outlined,
                        label: '歌词',
                        onTap: () => _closeThen(context, pageContext, () => showLyricsSheet(pageContext, latest)),
                      ),
                    item(
                      icon: Icons.album_outlined,
                      label: '跳到专辑',
                      subtitle: latest.album.isEmpty ? '未知专辑' : latest.album,
                      onTap: () => _closeThen(context, pageContext, () {
                        pageRef.read(selectionProvider.notifier).clear();
                        Navigator.of(pageContext).push(
                          MaterialPageRoute<void>(
                            builder: (_) => AlbumDetailPage(albumId: latest.albumId, title: latest.album),
                          ),
                        );
                      }),
                    ),
                    item(
                      icon: Icons.person_outline,
                      label: '跳到歌手',
                      subtitle: latest.artist,
                      onTap: () => _closeThen(context, pageContext, () {
                        pageRef.read(selectionProvider.notifier).clear();
                        Navigator.of(pageContext).push(
                          MaterialPageRoute<void>(builder: (_) => ArtistDetailPage(name: latest.artist)),
                        );
                      }),
                    ),
                    if (onRemoveFromPlaylist != null) ...[
                      const Divider(height: 1),
                      item(
                        icon: Icons.playlist_remove,
                        label: '从我的歌单移除',
                        onTap: () => _closeThen(context, pageContext, () async {
                          await onRemoveFromPlaylist!(latest);
                          if (pageContext.mounted) showAppSnack(pageContext, '已从我的歌单移除');
                        }),
                      ),
                    ],
                    const Divider(height: 1),
                    item(
                      icon: Icons.delete_outline,
                      label: '删除',
                      color: kDangerColor,
                      onTap: () => _closeThen(context, pageContext, () async {
                        final done = await confirmAndDeleteTracks(pageContext, pageRef, [single]);
                        if (done && pageContext.mounted) {
                          pageRef.read(selectionProvider.notifier).clear();
                        }
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 行尾操作（时长 + ⋮）与批量操作栏
// ---------------------------------------------------------------------------

/// 曲目行尾的紧凑操作区：时长 + `⋮` 单曲菜单按钮。
class TrackMenuButton extends ConsumerWidget {
  const TrackMenuButton({
    super.key,
    required this.track,
    this.queue,
    this.queueIndex,
    this.showAlbum = false,
    this.onRemoveFromPlaylist,
  });

  final Track track;
  final List<Track>? queue;
  final int? queueIndex;
  final bool showAlbum;
  final Future<void> Function(Track track)? onRemoveFromPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(playerProvider.select((s) => s.current));
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final accent = ref.watch(accentColorProvider);
    final isCurrent = isSameTrack(current, track);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showAlbum)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 64),
            child: Text(
              track.album,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.appColors.textMuted, fontSize: 11),
            ),
          ),
        if (showAlbum) const SizedBox(width: 6),
        Text(
          _fmtMs(track.durationMs),
          style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
        ),
        if (isCurrent)
          SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: PlayingBarsIndicator(
                animating: playing,
                color: accent,
                width: 22,
                height: 20,
              ),
            ),
          )
        else
          IconButton(
            tooltip: '歌曲菜单',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            icon: Icon(Icons.more_vert, size: 24, color: context.appColors.textSecondary),
            onPressed: () => showTrackMenu(
              context,
              ref,
              track,
              queue: queue,
              queueIndex: queueIndex,
              onRemoveFromPlaylist: onRemoveFromPlaylist,
            ),
          ),
      ],
    );
  }
}

/// 批量操作栏（替换底部 Dock 滑入）：下一首播放 / 加入队列 / 加入我的歌单 /
/// 分享 / 删除 / 更多（我的歌单详情额外提供「从我的歌单移除」）。
class BatchActionBar extends ConsumerWidget {
  const BatchActionBar({
    super.key,
    required this.tracks,
    this.onRemoveFromPlaylist,
    this.onRemoveFromRecent,
  });

  final List<Track> tracks;
  final Future<void> Function(Track track)? onRemoveFromPlaylist;

  /// 最近播放页传入：把批量栏的「删除」替换为只移出最近播放的「移除」。
  final Future<void> Function(List<Track> tracks)? onRemoveFromRecent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentColorProvider);
    final ops = ref.read(batchOperationsProvider);
    final sel = ref.read(selectionProvider.notifier);

    Future<void> showResult(BatchResult result) async {
      if (!context.mounted) return;
      showAppSnack(context, result.message);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      child: Material(
        color: context.appColors.surface,
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: context.appColors.divider.withValues(alpha: 0.7)),
          ),
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.symmetric(vertical: 4),
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  _BatchItem(
                    icon: Icons.skip_next_rounded,
                    label: '下一首播放',
                    color: accent,
                    onTap: tracks.isEmpty
                        ? null
                        : () async {
                            final list = [...tracks];
                            final r = await ops.playNext(ref, list);
                            sel.clear();
                            if (context.mounted) showAppSnack(context, r.message);
                          },
                  ),
                  _BatchItem(
                    icon: Icons.queue_music_rounded,
                    label: '加入队列',
                    color: accent,
                    onTap: tracks.isEmpty
                        ? null
                        : () async {
                            final list = [...tracks];
                            final r = await ops.addToQueue(ref, list);
                            sel.clear();
                            await showResult(r);
                          },
                  ),
                  _BatchItem(
                    icon: Icons.playlist_add_rounded,
                    label: '加入我的歌单',
                    color: accent,
                    onTap: tracks.isEmpty
                        ? null
                        : () => showAddToPlaylistsSheet(context, ref, [...tracks]),
                  ),
                  _BatchItem(
                    icon: Icons.share_outlined,
                    label: '分享',
                    color: accent,
                    onTap: tracks.isEmpty
                        ? null
                        : () => shareTracks(context, ref, [...tracks]),
                  ),
                  if (onRemoveFromRecent != null)
                    _BatchItem(
                      icon: Icons.remove_circle_outline_rounded,
                      label: '移除',
                      color: accent,
                      onTap: tracks.isEmpty
                          ? null
                          : () async {
                              final list = [...tracks];
                              await onRemoveFromRecent!(list);
                              sel.clear();
                              if (context.mounted) {
                                showAppSnack(context, '已从最近播放移除 ${list.length} 首');
                              }
                            },
                    )
                  else
                    _BatchItem(
                      icon: Icons.delete_outline_rounded,
                      label: '删除',
                      color: kDangerColor,
                      onTap: tracks.isEmpty
                          ? null
                          : () async {
                              final done = await confirmAndDeleteTracks(context, ref, [...tracks]);
                              if (done) sel.clear();
                            },
                    ),
                  if (onRemoveFromPlaylist != null)
                    _BatchItem(
                      icon: Icons.playlist_remove_rounded,
                      label: '从我的歌单移除',
                      color: accent,
                      onTap: tracks.isEmpty
                          ? null
                          : () async {
                              final list = [...tracks];
                              for (final t in list) {
                                await onRemoveFromPlaylist!(t);
                              }
                              sel.clear();
                              if (context.mounted) {
                                showAppSnack(context, '已从我的歌单移除 ${list.length} 首');
                              }
                            },
                    ),
                  _BatchItem(
                    icon: Icons.more_horiz_rounded,
                    label: '更多',
                    color: context.appColors.textSecondary,
                    onTap: tracks.isEmpty
                        ? null
                        : () => showBatchMoreSheet(
                              context,
                              ref,
                              [...tracks],
                              onRemoveFromPlaylist: onRemoveFromPlaylist,
                            ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BatchItem extends StatelessWidget {
  const _BatchItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 19, color: enabled ? color : context.appColors.textMuted),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  height: 1.1,
                  letterSpacing: -0.2,
                  color: enabled ? context.appColors.textPrimary : context.appColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 批量“更多”弹窗
// ---------------------------------------------------------------------------

/// 批量操作栏“更多”弹窗：播放选中 + 扩展功能（喜欢 / 评分 / 书签）；
/// 只选中 1 首时额外提供 歌曲信息 / 歌词（有则显示）/ 跳到专辑 / 跳到歌手。
Future<void> showBatchMoreSheet(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks, {
  Future<void> Function(Track track)? onRemoveFromPlaylist,
}) async {
  if (tracks.isEmpty) return;
  final pageContext = context;
  final pageRef = ref;
  final single = tracks.length == 1 ? tracks.first : null;
  bool singleHasLyrics = false;
  if (single != null) {
    singleHasLyrics = single.hasLyrics;
    if (!singleHasLyrics) {
      try {
        final res = await ref.read(lyricsLoaderProvider).load(path: single.path, embeddedLyrics: single.lyrics);
        singleHasLyrics = res.hasLyrics;
      } catch (_) {
        singleHasLyrics = false;
      }
    }
  }
  if (!pageContext.mounted) return;
  await showModalBottomSheet<void>(
    context: pageContext,
    isScrollControlled: true,
    backgroundColor: context.appColors.surface,
    shape: sheetShape(),
    builder: (sheetContext) => Consumer(
      builder: (context, sheetRef, _) {
        final fresh = [for (final t in tracks) _freshTrack(sheetRef, t)];
        final likedAll = _allLiked(fresh);
        final accent = sheetRef.watch(accentColorProvider);
        Widget item({
          required IconData icon,
          required String label,
          String? subtitle,
          Color? color,
          VoidCallback? onTap,
        }) =>
            ListTile(
              dense: true,
              leading: Icon(icon, color: color ?? context.appColors.textSecondary, size: 20),
              title: Text(label, style: TextStyle(color: color ?? context.appColors.textPrimary, fontSize: 13.5)),
              subtitle: subtitle == null
                  ? null
                  : Text(subtitle, style: TextStyle(color: context.appColors.textMuted, fontSize: 11)),
              onTap: onTap,
            );
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.76),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SheetHeader(
                  title: '更多操作（已选 ${fresh.length} 首）',
                  trailing: IconButton(
                    tooltip: '关闭',
                    icon: Icon(Icons.close, color: context.appColors.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        item(
                          icon: Icons.play_arrow_rounded,
                          label: '播放选中',
                          onTap: () => _closeThen(context, pageContext, () async {
                            final q = [for (final t in fresh) t];
                            await pageRef.read(playerProvider.notifier).playQueue(q, 0);
                            pageRef.read(selectionProvider.notifier).clear();
                            if (pageContext.mounted) openNowPlaying(pageContext);
                          }),
                        ),
                        item(
                          icon: likedAll ? Icons.favorite : Icons.favorite_border,
                          label: likedAll ? '取消喜欢' : '喜欢',
                          color: likedAll ? kDangerColor : null,
                          onTap: () => _closeThen(context, pageContext, () async {
                            final target = await pageRef.read(trackActionsProvider).toggleLiked(pageRef, fresh);
                            pageRef.read(selectionProvider.notifier).clear();
                            if (pageContext.mounted) {
                              showAppSnack(pageContext, target ? '已喜欢 ${fresh.length} 首' : '已取消喜欢 ${fresh.length} 首');
                            }
                          }),
                        ),
                        item(
                          icon: Icons.star_border_rounded,
                          label: '评分',
                          onTap: () => _closeThen(context, pageContext, () async {
                            await showRatingDialog(pageContext, pageRef, fresh);
                            pageRef.read(selectionProvider.notifier).clear();
                          }),
                        ),
                        item(
                          icon: Icons.bookmark_border,
                          label: '书签',
                          subtitle: fresh.any((t) => t.hasBookmark) ? '已设置书签' : '保存播放进度 / 清除书签',
                          color: fresh.any((t) => t.hasBookmark) ? accent : null,
                          onTap: () => _closeThen(context, pageContext, () async {
                            await showBookmarkSheet(pageContext, pageRef, fresh);
                            pageRef.read(selectionProvider.notifier).clear();
                          }),
                        ),
                        if (onRemoveFromPlaylist != null)
                          item(
                            icon: Icons.playlist_remove,
                            label: '从我的歌单移除',
                            subtitle: '移除选中的 ${fresh.length} 首',
                            onTap: () => _closeThen(context, pageContext, () async {
                              for (final t in fresh) {
                                await onRemoveFromPlaylist(t);
                              }
                              pageRef.read(selectionProvider.notifier).clear();
                              if (pageContext.mounted) {
                                showAppSnack(pageContext, '已从我的歌单移除 ${fresh.length} 首');
                              }
                            }),
                          ),
                        if (single != null) ...[
                          const Divider(height: 1),
                          item(
                            icon: Icons.info_outline,
                            label: '歌曲信息',
                            onTap: () => _closeThen(context, pageContext, () {
                              showTrackInfoSheet(pageContext, fresh.first);
                            }),
                          ),
                          if (singleHasLyrics)
                            item(
                              icon: Icons.lyrics_outlined,
                              label: '歌词',
                              onTap: () => _closeThen(context, pageContext, () {
                                showLyricsSheet(pageContext, fresh.first);
                              }),
                            ),
                          item(
                            icon: Icons.album_outlined,
                            label: '跳到专辑',
                            subtitle: fresh.first.album,
                            onTap: () => _closeThen(context, pageContext, () {
                              pageRef.read(selectionProvider.notifier).clear();
                              Navigator.of(pageContext).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => AlbumDetailPage(albumId: fresh.first.albumId, title: fresh.first.album),
                                ),
                              );
                            }),
                          ),
                          item(
                            icon: Icons.person_outline,
                            label: '跳到歌手',
                            subtitle: fresh.first.artist,
                            onTap: () => _closeThen(context, pageContext, () {
                              pageRef.read(selectionProvider.notifier).clear();
                              Navigator.of(pageContext).push(
                                MaterialPageRoute<void>(builder: (_) => ArtistDetailPage(name: fresh.first.artist)),
                              );
                            }),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

// ---------------------------------------------------------------------------
// 加入我的歌单（多选我的歌单弹窗）
// ---------------------------------------------------------------------------

/// 多选我的歌单弹窗：复选框 + 全选 / 新建我的歌单；确认后把 [tracks] 加入所选我的歌单
/// （已存在的自动跳过并提示数量）。
Future<void> showAddToPlaylistsSheet(BuildContext context, WidgetRef ref, List<Track> tracks) async {
  if (tracks.isEmpty) return;
  List<PlaylistSummary> choices;
  try {
    choices = await ref.read(playlistsProvider.future);
  } catch (_) {
    choices = const <PlaylistSummary>[];
  }
  if (!context.mounted) return;
  final selected = await showModalBottomSheet<List<({int id, String name})>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.appColors.surface,
    shape: sheetShape(),
    builder: (_) => _AddToPlaylistsSheet(playlists: choices, count: tracks.length),
  );
  if (selected == null || selected.isEmpty || !context.mounted) return;
  final result = await ref.read(batchOperationsProvider).addToPlaylists(ref, tracks, selected);
  if (!context.mounted) return;
  showAppSnack(context, result.message);
  ref.read(selectionProvider.notifier).clear();
}

class _AddToPlaylistsSheet extends ConsumerStatefulWidget {
  const _AddToPlaylistsSheet({required this.playlists, required this.count});

  final List<PlaylistSummary> playlists;
  final int count;

  @override
  ConsumerState<_AddToPlaylistsSheet> createState() => _AddToPlaylistsSheetState();
}

class _AddToPlaylistsSheetState extends ConsumerState<_AddToPlaylistsSheet> {
  late List<PlaylistSummary> _items;
  final Set<int> _selected = <int>{};

  @override
  void initState() {
    super.initState();
    _items = [...widget.playlists];
  }

  void _toggleAll() {
    setState(() {
      if (_items.isNotEmpty && _selected.length >= _items.length) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(_items.map((p) => p.id));
      }
    });
  }

  Future<void> _createNew() async {
    final name = await promptPlaylistName(context, title: '新建我的歌单', confirm: '创建');
    if (name == null || name.trim().isEmpty || !mounted) return;
    final id = await ref.read(playlistsProvider.notifier).create(name.trim());
    List<PlaylistSummary> refreshed;
    try {
      refreshed = await ref.read(playlistsProvider.future);
    } catch (_) {
      refreshed = _items;
    }
    if (!mounted) return;
    setState(() {
      _items = [...refreshed];
      _selected.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(accentColorProvider);
    final allSelected = _items.isNotEmpty && _selected.length >= _items.length;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.74),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              title: '将选中的 ${widget.count} 首加入我的歌单',
              trailing: IconButton(
                tooltip: '关闭',
                icon: Icon(Icons.close, color: context.appColors.textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _items.isEmpty ? null : _toggleAll,
                    child: Text(allSelected ? '取消全选' : '全选'),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _createNew,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('新建我的歌单'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: _items.isEmpty
                  ? Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('还没有我的歌单，请先新建', style: TextStyle(color: context.appColors.textSecondary)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: _items.length,
                      itemBuilder: (context, i) {
                        final p = _items[i];
                        return CheckboxListTile(
                          dense: true,
                          value: _selected.contains(p.id),
                          activeColor: accent,
                          secondary: Icon(Icons.playlist_play, color: accent),
                          title: Text(p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: context.appColors.textPrimary, fontSize: 14.5)),
                          subtitle: Text('${p.trackCount} 首',
                              style: TextStyle(color: context.appColors.textSecondary, fontSize: 12)),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _selected.add(p.id);
                            } else {
                              _selected.remove(p.id);
                            }
                          }),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _selected.isEmpty ? '请选择至少一个我的歌单' : '已选择 ${_selected.length} 个我的歌单',
                      style: TextStyle(color: context.appColors.textMuted, fontSize: 12),
                    ),
                  ),
                  FilledButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () {
                            final targets = <({int id, String name})>[
                              for (final p in _items)
                                if (_selected.contains(p.id)) (id: p.id, name: p.name),
                            ];
                            Navigator.of(context).pop(targets);
                          },
                    child: Text('加入 (${_selected.length})'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 喜欢 / 评分 / 书签
// ---------------------------------------------------------------------------

/// 5 星评分弹窗（可清除评分）；应用到 [tracks] 中的每一首。
Future<void> showRatingDialog(BuildContext context, WidgetRef ref, List<Track> tracks) async {
  if (tracks.isEmpty) return;
  var rating = tracks.length == 1 ? tracks.first.rating : 0;
  final result = await showDialog<int>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        final accent = ref.read(accentColorProvider);
        return AlertDialog(
          backgroundColor: context.appColors.surface,
          title: Text('评分', style: TextStyle(color: context.appColors.textPrimary)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tracks.length == 1 ? tracks.first.title : '为选中的 ${tracks.length} 首曲目评分',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.appColors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      tooltip: '$i 星',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        i <= rating ? Icons.star_rounded : Icons.star_border_rounded,
                        color: i <= rating ? const Color(0xFFFFC107) : accent.withValues(alpha: 0.6),
                        size: 30,
                      ),
                      onPressed: () => setDialogState(() => rating = i),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(0),
              child: const Text('清除评分'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(rating),
              child: const Text('确定'),
            ),
          ],
        );
      },
    ),
  );
  if (result == null || !context.mounted) return;
  final repo = ref.read(libraryRepositoryProvider);
  for (final t in tracks) {
    if (t.id > 0) await repo.setRating(t.id, result);
  }
  await ref.read(trackActionsProvider).syncAll(ref);
  if (context.mounted) {
    showAppSnack(context, result == 0 ? '已清除评分' : '已评 $result 星');
  }
}

/// 书签弹窗：保存当前播放进度为书签 / 从书签续播 / 清除书签。
Future<void> showBookmarkSheet(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks, {
  List<Track>? queue,
  int? queueIndex,
}) async {
  if (tracks.isEmpty) return;
  final pageContext = context;
  final pageRef = ref;
  final snap = ref.read(playerProvider);
  final current = snap.current;
  final currentInTracks = current != null && tracks.any((t) => t.id == current.id);
  final pos = snap.position;
  final single = tracks.length == 1 ? tracks.first : null;

  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: context.appColors.surface,
    shape: sheetShape(),
    builder: (sheetContext) => Consumer(
      builder: (context, sheetRef, _) {
        final fresh = [for (final t in tracks) _freshTrack(sheetRef, t)];
        final one = fresh.length == 1 ? fresh.first : null;
        final anyBookmark = fresh.any((t) => t.hasBookmark);
        final accent = sheetRef.watch(accentColorProvider);
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHeader(title: '书签'),
              const Divider(height: 1),
              ListTile(
                enabled: currentInTracks && pos > Duration.zero,
                leading: Icon(Icons.bookmark_add_outlined, color: accent),
                title: Text('保存当前播放进度为书签', style: TextStyle(color: context.appColors.textPrimary, fontSize: 14.5)),
                subtitle: Text(
                  currentInTracks && pos > Duration.zero ? '当前进度 ${_fmtMs(pos.inMilliseconds)}' : '当前未在播放选中曲目',
                  style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                ),
                onTap: currentInTracks && pos > Duration.zero
                    ? () => Navigator.of(sheetContext).pop('save')
                    : null,
              ),
              if (one != null && one.hasBookmark)
                ListTile(
                  leading: Icon(Icons.play_circle_outline, color: accent),
                  title: Text('从书签续播', style: TextStyle(color: context.appColors.textPrimary, fontSize: 14.5)),
                  subtitle: Text('从 ${_fmtMs(one.bookmarkMs)} 继续播放',
                      style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5)),
                  onTap: () => Navigator.of(sheetContext).pop('resume'),
                ),
              if (anyBookmark)
                ListTile(
                  leading: const Icon(Icons.bookmark_remove_outlined, color: kDangerColor),
                  title: Text('清除书签', style: TextStyle(color: context.appColors.textPrimary, fontSize: 14.5)),
                  onTap: () => Navigator.of(sheetContext).pop('clear'),
                ),
            ],
          ),
        );
      },
    ),
  );
  if (action == null || !pageContext.mounted) return;
  final actions = pageRef.read(trackActionsProvider);
  if (action == 'save') {
    final ms = pos.inMilliseconds;
    await actions.setBookmark(pageRef, tracks, ms);
    if (pageContext.mounted) showAppSnack(pageContext, '已保存书签（${_fmtMs(ms)}）');
  } else if (action == 'clear') {
    await actions.setBookmark(pageRef, tracks, 0);
    if (pageContext.mounted) showAppSnack(pageContext, '已清除书签');
  } else if (action == 'resume' && single != null && single.hasBookmark) {
    final start = Duration(milliseconds: single.bookmarkMs);
    final player = pageRef.read(playerProvider.notifier);
    final q = queue;
    if (q != null && q.isNotEmpty) {
      var idx = queueIndex ?? q.indexWhere((t) => t.id == single.id);
      if (idx < 0) idx = 0;
      await player.playQueue(q, idx, startPosition: start);
    } else {
      await player.playQueue([single], 0, startPosition: start);
    }
    if (pageContext.mounted) openNowPlaying(pageContext);
  }
}

// ---------------------------------------------------------------------------
// 分享 / 删除
// ---------------------------------------------------------------------------

/// 调起系统分享：可直接授权分享音频文件时分享文件，否则回退为 `标题 - 歌手` 文本。
Future<void> shareTracks(BuildContext context, WidgetRef ref, List<Track> tracks) async {
  if (tracks.isEmpty) return;
  final outcome = await ref.read(fileActionsProvider).shareTracks(tracks);
  if (!context.mounted) return;
  switch (outcome.mode) {
    case ShareMode.files:
      showAppSnack(context, '已打开系统分享');
    case ShareMode.text:
      showAppSnack(context, '已分享歌曲信息：${shareFallbackText(tracks)}');
    case ShareMode.failed:
      showAppSnack(context, '无法打开系统分享${outcome.message == null ? '' : '：${outcome.message}'}');
  }
}

/// 删除曲目（真删除手机音频文件，二次确认写明不可恢复）。
///
/// - 本地文件直接删、SAF 用 DocumentsContract.deleteDocument、MediaStore 用 ContentResolver.delete；
/// - 成功的从曲库移除；
/// - 无权限 / 失败时提示原因并提供「仅从曲库移除」。
/// 返回是否确认了删除操作（取消返回 false）；batch 栏据此清空选择。
Future<bool> confirmAndDeleteTracks(BuildContext context, WidgetRef ref, List<Track> tracks) async {
  if (tracks.isEmpty) return false;
  final n = tracks.length;
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: context.appColors.surface,
      title: Text(n == 1 ? '删除歌曲' : '删除 $n 首歌曲', style: TextStyle(color: context.appColors.textPrimary)),
      content: Text(
        n == 1
            ? '将从手机中永久删除音频文件“${tracks.first.title}”，删除后不可恢复。\n同时会从曲库、我的歌单与最近播放中移除。'
            : '将从手机中永久删除选中的 $n 首音频文件，删除后不可恢复。\n同时会从曲库、我的歌单与最近播放中移除。',
        style: TextStyle(color: context.appColors.textSecondary, height: 1.5),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('删除', style: TextStyle(color: kDangerColor)),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;

  final fileActions = ref.read(fileActionsProvider);
  final succeeded = <Track>[];
  final failed = <(Track, DeleteOutcome)>[];
  for (final t in tracks) {
    final out = await fileActions.deleteTrack(t);
    if (out.deleted) {
      succeeded.add(t);
    } else {
      failed.add((t, out));
    }
  }
  final trackActions = ref.read(trackActionsProvider);
  if (succeeded.isNotEmpty) {
    await trackActions.removeFromLibrary(ref, succeeded);
  }
  if (!context.mounted) return true;
  if (failed.isEmpty) {
    showAppSnack(context, '已删除 $n 首曲目');
    return true;
  }
  if (succeeded.isNotEmpty) {
    showAppSnack(context, '已删除 ${succeeded.length} 首，${failed.length} 首删除失败');
  }
  final reason = failed.first.$2.status == DeleteStatus.permissionDenied
      ? '没有删除手机文件的权限'
      : (failed.first.$2.message ?? '删除手机文件失败');
  final removeFromLib = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: context.appColors.surface,
      title: Text('${failed.length} 首未能删除手机文件', style: TextStyle(color: context.appColors.textPrimary)),
      content: Text(
        '$reason。\n是否仅从曲库移除${failed.length == 1 ? '这首曲目' : '这 ${failed.length} 首曲目'}？（手机上的音频文件会保留）',
        style: TextStyle(color: context.appColors.textSecondary, height: 1.5),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('保留在曲库'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('仅从曲库移除', style: TextStyle(color: kDangerColor)),
        ),
      ],
    ),
  );
  if (removeFromLib == true) {
    final failedTracks = [for (final f in failed) f.$1];
    await trackActions.removeFromLibrary(ref, failedTracks);
    if (context.mounted) {
      showAppSnack(context, '已从曲库移除 ${failedTracks.length} 首曲目');
    }
  }
  return true;
}

/// 歌词弹窗（单曲菜单“歌词”用）：展示本地 .lrc / 内嵌歌词；当前曲目高亮并支持点击跳转。
Future<void> showLyricsSheet(BuildContext context, Track track) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.appColors.surface,
    shape: sheetShape(),
    builder: (_) => _LyricsSheet(track: track),
  );
}

class _LyricsSheet extends ConsumerWidget {
  const _LyricsSheet({required this.track});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(lyricsProvider(track));
    final accent = ref.watch(accentColorProvider);
    final current = ref.watch(currentTrackProvider);
    final isCurrent = current != null && current.id == track.id;
    final activeIndex = isCurrent ? ref.watch(currentLyricIndexProvider) : -1;
    final result = async.value;
    final hasLyrics = result?.hasLyrics ?? false;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            SheetHeader(
              title: hasLyrics
                  ? (result!.source == LyricsSource.lrcFile ? '歌词 · 本地歌词' : '歌词 · 内嵌歌词')
                  : '歌词',
              trailing: IconButton(
                tooltip: '关闭',
                icon: Icon(Icons.close, color: context.appColors.textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: async.isLoading && result == null
                  ? const Center(child: CircularProgressIndicator())
                  : !hasLyrics
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lyrics_outlined, size: 48, color: context.appColors.textMuted),
                              SizedBox(height: 10),
                              Text('暂无歌词', style: TextStyle(color: context.appColors.textSecondary, fontSize: 15)),
                            ],
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                          itemCount: result!.lyrics.lines.length,
                          itemBuilder: (context, i) {
                            final line = result.lyrics.lines[i];
                            final active = i == activeIndex;
                            return InkWell(
                              onTap: isCurrent
                                  ? () => ref
                                      .read(playerProvider.notifier)
                                      .seek(Duration(milliseconds: line.timeMs))
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 7),
                                child: Text(
                                  line.text.isEmpty ? '♪' : line.text,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: active ? accent : context.appColors.textSecondary,
                                    fontSize: active ? 16 : 14,
                                    fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
