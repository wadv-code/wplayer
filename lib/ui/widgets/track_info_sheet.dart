import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/track.dart';
import 'album_tile.dart';
import 'track_tile.dart';

/// 曲目信息弹窗：展示完整音频标签（封面、标题、歌手、专辑、专辑歌手、流派、年份、
/// 曲目号、碟号、作曲、格式 / 比特率 / 采样率、路径、内嵌歌词与备注）。
Future<void> showTrackInfoSheet(BuildContext context, Track track) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.appColors.surface,
    builder: (_) => _TrackInfoSheet(track: track),
  );
}

class _TrackInfoSheet extends StatelessWidget {
  const _TrackInfoSheet({required this.track});

  final Track track;

  static String _orUnknown(String value) {
    final v = value.trim();
    return v.isEmpty ? '未知' : v;
  }

  @override
  Widget build(BuildContext context) {
    final trackNo = track.trackNumber > 0
        ? '${track.trackNumber}${track.trackTotal > 0 ? ' / ${track.trackTotal}' : ''}'
        : '未知';
    final discNo = track.discNumber > 0 ? '${track.discNumber}' : '未知';
    final quality = track.qualitySummary.isEmpty ? '未知' : track.qualitySummary;
    final year = track.year > 0 ? '${track.year}' : '未知';
    final rows = <(String, String)>[
      ('专辑', _orUnknown(track.album)),
      ('专辑歌手', _orUnknown(track.effectiveAlbumArtist)),
      ('歌手', _orUnknown(track.artist)),
      ('流派', _orUnknown(track.genre)),
      ('年份', year),
      ('曲目', trackNo),
      ('碟号', discNo),
      ('作曲 / 词曲', _orUnknown(track.composer)),
      ('时长', TrackTile.formatDuration(track.durationMs)),
      ('音质', quality),
      ('内嵌歌词', track.hasLyrics ? '有（${track.lyrics.trim().split('\n').length} 行）' : '无'),
      ('备注', _orUnknown(track.comment)),
      ('文件路径', _orUnknown(track.path)),
    ];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 32,
                  height: 3,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: context.appColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AlbumCover(
                    album: track.album,
                    artworkKey: track.artworkKey,
                    size: 68,
                    radius: 9,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.appColors.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          track.artist,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          [track.album, if (track.year > 0) '${track.year}']
                              .where((s) => s.trim().isNotEmpty)
                              .join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 4),
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 78,
                        child: Text(
                          r.$1,
                          style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          r.$2,
                          style: TextStyle(color: context.appColors.textPrimary, fontSize: 12.5),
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
