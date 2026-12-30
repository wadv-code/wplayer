import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/track.dart';
import 'library_provider.dart';
import 'playlist_provider.dart';

/// 最近播放（从 recent_plays 表按 playedAt 倒序读取，同一曲目只保留最新一条）。
/// 播放开始时 [PlayerNotifier] 写入记录后调用 [RecentPlaysNotifier.refresh]。
class RecentPlaysNotifier extends AsyncNotifier<List<Track>> {
  @override
  Future<List<Track>> build() => ref.watch(libraryRepositoryProvider).recentTracks();

  Future<void> refresh() async {
    final next = await AsyncValue.guard(
      () => ref.read(libraryRepositoryProvider).recentTracks(),
    );
    if (!ref.mounted) return;
    state = next;
  }

  Future<void> clear() async {
    await ref.read(libraryRepositoryProvider).clearRecent();
    await refresh();
  }

  /// 仅从最近播放移除曲目，不删除曲库与本地文件。
  Future<void> removeTracks(Iterable<int> ids) async {
    await ref.read(libraryRepositoryProvider).removeRecentTracks(ids);
    await refresh();
  }
}

final recentPlaysProvider =
    AsyncNotifierProvider<RecentPlaysNotifier, List<Track>>(RecentPlaysNotifier.new);

/// 可供“加入我的歌单”选择的我的歌单（概要）。
final addToPlaylistChoicesProvider = Provider<List<PlaylistSummary>>((ref) {
  return ref.watch(playlistsProvider).value ?? const <PlaylistSummary>[];
});
