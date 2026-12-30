import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../state/library_provider.dart';
import '../../state/player_provider.dart';
import '../../state/settings_provider.dart';
import '../widgets/album_tile.dart';
import '../widgets/now_playing_route.dart';
import '../widgets/selection_host.dart';
import '../widgets/track_tile.dart';

/// 专辑详情页：封面、专辑名 / 歌手 / 曲目数 / 总时长 + “播放全部” + 曲目列表。
class AlbumDetailPage extends ConsumerWidget {
  const AlbumDetailPage({super.key, required this.albumId, required this.title});

  final int albumId;

  /// 专辑名（分组数据里已带，作为兜底标题；曲库刷新后仍按 [albumId] 重新取组）。
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(albumGroupsProvider);
    AlbumGroup? group;
    for (final g in groups) {
      if (g.id == albumId) {
        group = g;
        break;
      }
    }
    final accent = ref.watch(accentColorProvider);
    if (group == null) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: Center(
          child: Text('该专辑里没有曲目了', style: TextStyle(color: context.appColors.textSecondary)),
        ),
      );
    }
    final album = group;
    final tracks = album.tracks;
    final player = ref.read(playerProvider.notifier);
    final extras = <String>[
      if (album.year > 0) '${album.year}',
      if (album.genre.isNotEmpty) album.genre,
      if (album.quality.isNotEmpty) album.quality,
    ];
    final showAlbumArtist =
        album.albumArtist.isNotEmpty && album.albumArtist != album.artist;
    return SelectionHost(
      tracks: tracks,
      appBar: AppBar(title: Text(album.name)),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AlbumCover(album: album.name, artworkKey: album.artworkKey, size: 92, radius: 12),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          album.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.appColors.textPrimary,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          album.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
                        ),
                        if (showAlbumArtist) ...[
                          const SizedBox(height: 1),
                          Text(
                            '专辑歌手：${album.albumArtist}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5),
                          ),
                        ],
                        if (extras.isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Text(
                            extras.join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                          ),
                        ],
                        const SizedBox(height: 2),
                        Text(
                          '${album.trackCount} 首 · ${TrackTile.formatDuration(album.durationMs)}',
                          style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                        ),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: tracks.isEmpty
                              ? null
                              : () {
                                  player.playQueue(tracks, 0);
                                  openNowPlaying(context);
                                },
                          icon: const Icon(Icons.play_arrow_rounded, size: 18),
                          label: const Text('播放全部'),
                          style: FilledButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: Divider(height: 1)),
          TrackListView(tracks: tracks, sliver: true),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
    );
  }
}
