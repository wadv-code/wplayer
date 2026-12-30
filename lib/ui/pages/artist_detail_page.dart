import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../state/library_provider.dart';
import '../../state/player_provider.dart';
import '../../state/settings_provider.dart';
import '../widgets/album_tile.dart';
import '../widgets/now_playing_route.dart';
import '../widgets/selection_host.dart';
import 'album_detail_page.dart';

/// 歌手详情页：头像占位、歌手名 / 曲目数 / 专辑数 + “播放全部” + 专辑横条 + 曲目列表。
class ArtistDetailPage extends ConsumerWidget {
  const ArtistDetailPage({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(artistGroupsProvider);
    ArtistGroup? group;
    for (final g in groups) {
      if (g.name == name) {
        group = g;
        break;
      }
    }
    final accent = ref.watch(accentColorProvider);
    if (group == null) {
      return Scaffold(
        appBar: AppBar(title: Text(name)),
        body: Center(
          child: Text('该歌手下没有曲目了', style: TextStyle(color: context.appColors.textSecondary)),
        ),
      );
    }
    final artist = group;
    final tracks = artist.tracks;
    final player = ref.read(playerProvider.notifier);
    // 只列出该歌手名下至少有一首曲目的专辑（空名专辑以“未知专辑”归到 albumId 0）。
    final albumIds = <int>{};
    final albums = <({int id, String name, String artworkKey})>[];
    for (final t in tracks) {
      if (!albumIds.add(t.albumId)) continue;
      final artwork = tracks.firstWhere(
        (x) => x.albumId == t.albumId && x.hasArtwork,
        orElse: () => t,
      ).artworkKey;
      albums.add((id: t.albumId, name: t.album, artworkKey: artwork));
    }
    return SelectionHost(
      tracks: tracks,
      appBar: AppBar(title: Text(artist.name)),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
              child: Row(
                children: [
                  ClipOval(
                    child: AlbumCover(
                      album: artist.name,
                      artworkKey: artist.artworkKey,
                      size: 80,
                      radius: 40,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          artist.name,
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
                          '${artist.trackCount} 首曲目 · ${artist.albumCount} 张专辑',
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
          if (albums.isNotEmpty)
            SliverToBoxAdapter(
              child: AlbumStrip(
                albums: albums,
                onTapAlbum: (id, title) => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => AlbumDetailPage(albumId: id, title: title)),
                ),
              ),
            ),
          const SliverToBoxAdapter(child: Divider(height: 1)),
          TrackListView(tracks: tracks, showAlbum: true, sliver: true),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
    );
  }
}
