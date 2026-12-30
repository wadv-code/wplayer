import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/track.dart';
import 'library_provider.dart';
import 'player_provider.dart';
import 'playlist_provider.dart';
import 'recent_provider.dart';

/// 曲目扩展功能（喜欢 / 星级评分 / 书签）与真删除后的曲库同步。
class TrackActions {
  const TrackActions();

  /// 刷新受曲目状态变化影响的所有列表与播放器当前队列快照。
  Future<void> syncAll(WidgetRef ref) async {
    await ref.read(libraryProvider.notifier).refresh();
    await ref.read(playerProvider.notifier).syncLibraryTracks();
    await ref.read(playlistsProvider.notifier).refresh();
    await ref.read(recentPlaysProvider.notifier).refresh();
  }

  /// 设置一批曲目的喜欢状态。
  Future<void> setLiked(WidgetRef ref, Iterable<Track> tracks, bool liked) async {
    final ids = [for (final t in tracks) if (t.id > 0) t.id];
    if (ids.isEmpty) return;
    await ref.read(libraryRepositoryProvider).setLiked(ids, liked);
    await syncAll(ref);
  }

  /// 切换一批曲目的喜欢状态：全部已喜欢 → 取消喜欢，否则全部设为喜欢。
  Future<bool> toggleLiked(WidgetRef ref, List<Track> tracks) async {
    final target = !(tracks.isNotEmpty && tracks.every((t) => t.liked));
    await setLiked(ref, tracks, target);
    return target;
  }

  /// 设置星级评分（0 表示清除评分）。
  Future<void> setRating(WidgetRef ref, Track track, int rating) async {
    if (track.id <= 0) return;
    await ref.read(libraryRepositoryProvider).setRating(track.id, rating);
    await syncAll(ref);
  }

  /// 设置书签进度（毫秒；0 表示清除）。
  Future<void> setBookmark(WidgetRef ref, Iterable<Track> tracks, int bookmarkMs) async {
    final ids = [for (final t in tracks) if (t.id > 0) t.id];
    if (ids.isEmpty) return;
    await ref.read(libraryRepositoryProvider).setBookmark(ids, bookmarkMs);
    await syncAll(ref);
  }

  /// 仅从曲库删除这些曲目（不碰手机文件）：清理数据库关联、播放队列并刷新所有列表。
  /// 返回真正从曲库移除的数量。
  Future<int> removeFromLibrary(WidgetRef ref, List<Track> tracks) async {
    final ids = [for (final t in tracks) if (t.id > 0) t.id];
    if (ids.isEmpty) return 0;
    final removed = await ref.read(libraryRepositoryProvider).deleteTracks(ids);
    await ref.read(playerProvider.notifier).removeTracks(ids);
    await syncAll(ref);
    return removed;
  }
}

final trackActionsProvider = Provider<TrackActions>((ref) => const TrackActions());
