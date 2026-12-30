import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/repositories/library_scanner.dart';
import '../../domain/models/track.dart';
import '../../state/settings_provider.dart';
import 'track_selection.dart';

/// 统一曲目行高（曲库 / 最近播放 / 我的歌单详情 / 专辑与歌手详情共用）。
const double kTrackRowHeight = 65;

/// 列表中的曲目行：圆角小封面 + 标题/歌手·专辑副标题 + 行尾操作。
///
/// - 非选择模式：行尾放 `时长 + ⋮`（由调用方通过 [trailing] 传入）。
/// - 选择模式（[selectionMode] = true）：行尾显示圆形勾选标记，选中行整行高亮。
class TrackTile extends ConsumerWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.onLongPress,
    this.trailing,
    this.selectionMode = false,
    this.selected = false,
    this.height = kTrackRowHeight,
  });

  final Track track;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;
  final bool selectionMode;
  final bool selected;
  final double height;

  static String formatDuration(int ms) {
    final d = Duration(milliseconds: ms);
    final m = d.inMinutes.toString();
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentColorProvider);
    final image = resolveTrackArtwork(track.artworkKey);
    const coverSize = 48.0;
    final Widget cover = ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: coverSize,
        height: coverSize,
        child: image == null
            ? _CoverPlaceholder(title: track.title)
            : Image(
                image: ResizeImage.resizeIfNeeded(128, 128, image),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _CoverPlaceholder(title: track.title),
              ),
      ),
    );

    final Widget? end = selectionMode
        ? SelectionCheck(selected: selected, color: accent)
        : trailing;

    return Material(
      color: selected && selectionMode
          ? accent.withValues(alpha: 0.14)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.only(left: 12, right: 4),
            child: Row(
              children: [
                cover,
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (track.liked) ...[
                            const Icon(Icons.favorite, size: 13, color: Color(0xFFEF5350)),
                            const SizedBox(width: 4),
                          ],
                          Flexible(
                            child: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: selected && selectionMode ? accent : context.appColors.textPrimary,
                                fontSize: 17,
                                fontWeight: FontWeight.w500,
                                height: 1.2,
                              ),
                            ),
                          ),
                          if (track.rating > 0) ...[
                            const SizedBox(width: 5),
                            _RatingBadge(rating: track.rating),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        track.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.appColors.textSecondary,
                          fontSize: 13.5,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                if (end != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 2),
                    child: end,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RatingBadge extends StatelessWidget {
  const _RatingBadge({required this.rating});

  final int rating;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rating; i++)
          const Icon(Icons.star_rounded, size: 10, color: Color(0xFFFFC107)),
      ],
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final initial = title.isEmpty ? '?' : title.characters.first.toUpperCase();
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [context.appColors.surfaceHigh, context.appColors.divider],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(color: context.appColors.accent, fontWeight: FontWeight.w700, fontSize: 13.5),
      ),
    );
  }
}
