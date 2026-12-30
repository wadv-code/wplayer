import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/lyrics.dart';
import '../../domain/models/track.dart';
import 'player_provider.dart';

/// 当前曲目的歌词：从本地 .lrc 文件 / 内嵌歌词加载，随当前曲目切换（同一曲目只加载一次）。
final lyricsProvider = FutureProvider.autoDispose.family<LyricsResult, Track>((ref, track) async {
  final loader = ref.read(lyricsLoaderProvider);
  // 数据库里已保存的内嵌歌词（USLT / Vorbis LYRICS 等）直接传给加载器，
  // 这样 SAF content:// 曲目与扫描时读到歌词的曲目无需再次读文件。
  return loader.load(path: track.path, embeddedLyrics: track.lyrics);
});

/// 当前播放曲目的歌词（无当前曲目时返回空结果）。
final currentLyricsProvider = FutureProvider.autoDispose<LyricsResult>((ref) async {
  final track = ref.watch(currentTrackProvider);
  if (track == null) return LyricsResult.empty;
  return ref.watch(lyricsProvider(track).future);
});

/// 当前高亮歌词行索引（直接由 [currentLyricIndex] 从进度计算，UI 用 select 订阅）。
final currentLyricIndexProvider = Provider.autoDispose<int>((ref) {
  final lyrics = ref.watch(currentLyricsProvider).value;
  final position = ref.watch(playerProvider.select((s) => s.position));
  if (lyrics == null || !lyrics.hasLyrics) return -1;
  return currentLyricIndex(lyrics.lyrics.lines, position);
});
