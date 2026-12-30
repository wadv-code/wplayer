import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/library_repository.dart';
import '../domain/models/track.dart';
import 'library_provider.dart';

/// 我的歌单概要（卡片列表用）：名称、曲目数、总时长、前 4 首有封面曲目的封面关键字。
typedef PlaylistSummary = ({
  int id,
  String name,
  int createdAt,
  int trackCount,
  int durationMs,
  List<String> artworkKeys,
});

/// 全部我的歌单的概要，供“我的歌单”页卡片展示。
class PlaylistsNotifier extends AsyncNotifier<List<PlaylistSummary>> {
  @override
  Future<List<PlaylistSummary>> build() async {
    final repo = ref.watch(libraryRepositoryProvider);
    // 曲库刷新/重新扫描后曲目数、时长与封面可能变化，跟随刷新。
    ref.watch(libraryProvider.select((s) => s.value?.length));
    return _loadWith(repo);
  }

  /// 我的歌单增删改或曲库扫描（曲目数变化）后刷新概要。
  Future<void> refresh() async {
    state = await AsyncValue.guard(() => _loadWith(ref.read(libraryRepositoryProvider)));
  }

  Future<List<PlaylistSummary>> _loadWith(LibraryRepository repo) async {
    final playlists = await repo.playlists();
    final out = <PlaylistSummary>[];
    for (final p in playlists) {
      final tracks = await repo.playlistTracks(p.id);
      var durationMs = 0;
      final arts = <String>[];
      for (final t in tracks) {
        durationMs += t.durationMs < 0 ? 0 : t.durationMs;
        if (arts.length < 4 && t.hasArtwork) arts.add(t.artworkKey);
      }
      out.add((
        id: p.id,
        name: p.name,
        createdAt: p.createdAt,
        trackCount: tracks.length,
        durationMs: durationMs,
        artworkKeys: List.unmodifiable(arts),
      ));
    }
    return out;
  }

  /// 新建我的歌单，返回新歌单 id。
  Future<int> create(String name) async {
    final id = await ref.read(libraryRepositoryProvider).createPlaylist(name);
    await refresh();
    return id;
  }

  Future<void> rename(int playlistId, String name) async {
    await ref.read(libraryRepositoryProvider).renamePlaylist(playlistId, name);
    await refresh();
  }

  Future<void> delete(int playlistId) async {
    await ref.read(libraryRepositoryProvider).deletePlaylist(playlistId);
    await refresh();
  }

  /// 向我的歌单追加曲目（去重），返回是否新增成功。列表内曲目视图同步刷新。
  Future<bool> addTrack(int playlistId, int trackId) async {
    final added = await ref.read(libraryRepositoryProvider).addToPlaylist(playlistId, trackId);
    await refresh();
    ref.invalidate(playlistTracksProvider(playlistId));
    return added;
  }

  Future<void> removeTrack(int playlistId, int trackId) async {
    await ref.read(libraryRepositoryProvider).removeFromPlaylist(playlistId, trackId);
    await refresh();
    ref.invalidate(playlistTracksProvider(playlistId));
  }
}

final playlistsProvider =
    AsyncNotifierProvider<PlaylistsNotifier, List<PlaylistSummary>>(PlaylistsNotifier.new);

/// 单个我的歌单内的曲目（按 position 升序）。详情页按我的歌单 id 订阅。
final playlistTracksProvider =
    FutureProvider.autoDispose.family<List<Track>, int>((ref, playlistId) {
  final repo = ref.watch(libraryRepositoryProvider);
  // 曲目表刷新（重新扫描/删除/状态变化）后也重新读取，避免路径/标题/喜欢状态过期。
  ref.watch(libraryProvider);
  return repo.playlistTracks(playlistId);
});

/// 曲目 id → 已加入的我的歌单名称（按我的歌单列表顺序）。
/// 供“添加到我的歌单”抽屉在每首歌勾选框左侧以小字提示。
final playlistMembershipProvider =
    FutureProvider.autoDispose<Map<int, List<String>>>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  // 我的歌单增删改、加/移曲目都会刷新 playlistsProvider；曲库删除也会级联清理关联。
  ref.watch(playlistsProvider);
  ref.watch(libraryProvider.select((s) => s.value?.length));
  return repo.playlistNamesByTrack();
});
