import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/track.dart';
import 'library_provider.dart';
import 'player_provider.dart';
import 'playlist_provider.dart';

/// 长按多选批量操作类型。
enum BatchAction {
  addToPlaylist('加入我的歌单'),
  addToQueue('加入队列'),
  playNext('下一首播放');

  const BatchAction(this.label);

  final String label;
}

/// 批量操作执行结果。
class BatchResult {
  const BatchResult({required this.message, this.added = 0});

  final String message;
  final int added;
}

/// 批量操作逻辑（去重、计数），UI 与测试共用。
class BatchOperations {
  const BatchOperations();

  /// 把一批曲目加入指定我的歌单，返回新增数量（已存在的不重复添加）。
  Future<BatchResult> addToPlaylist(
    WidgetRef ref,
    Iterable<Track> tracks,
    int playlistId, {
    String? playlistName,
  }) async {
    final repo = ref.read(libraryRepositoryProvider);
    final existing = {for (final t in await repo.playlistTracks(playlistId)) t.id};
    final toAdd = [for (final t in tracks) if (t.id > 0 && existing.add(t.id)) t.id];
    final added = await repo.addTracksToPlaylist(playlistId, toAdd);
    final skipped = tracks.length - added;
    await ref.read(playlistsProvider.notifier).refresh();
    ref.invalidate(playlistTracksProvider(playlistId));
    final name = (playlistName == null || playlistName.isEmpty) ? '' : '「$playlistName」';
    return BatchResult(
      added: added,
      message: skipped > 0 ? '已加入$name $added 首，跳过 $skipped 首重复曲目' : '已加入$name $added 首曲目',
    );
  }

  /// 批量加入多个我的歌单（多选我的歌单弹窗用）：已存在的自动跳过。
  /// 只选一个我的歌单时消息与 [addToPlaylist] 保持一致；多个时汇总数量。
  Future<BatchResult> addToPlaylists(
    WidgetRef ref,
    List<Track> tracks,
    List<({int id, String name})> targets,
  ) async {
    if (targets.isEmpty) return const BatchResult(message: '未选择我的歌单', added: 0);
    if (targets.length == 1) {
      final t = targets.first;
      return addToPlaylist(ref, tracks, t.id, playlistName: t.name);
    }
    var added = 0;
    var skipped = 0;
    for (final t in targets) {
      final result = await addToPlaylist(ref, tracks, t.id, playlistName: t.name);
      added += result.added;
      skipped += tracks.length - result.added;
    }
    return BatchResult(
      added: added,
      message: skipped > 0
          ? '已加入 ${targets.length} 个我的歌单，新增 $added 首，跳过 $skipped 首重复曲目'
          : '已加入 ${targets.length} 个我的歌单，新增 $added 首曲目',
    );
  }

  /// 批量加入当前队列末尾，返回新增数量（已在队列中的跳过）。
  Future<BatchResult> addToQueue(WidgetRef ref, List<Track> tracks) async {
    final added = await ref.read(playerProvider.notifier).addToQueue(tracks);
    final skipped = tracks.length - added;
    return BatchResult(
      added: added,
      message: skipped > 0 ? '已加入队列 $added 首，跳过 $skipped 首重复曲目' : '已加入队列 $added 首曲目',
    );
  }

  /// 批量“下一首播放”：按选中顺序依次插到当前曲目之后（保持选中顺序）。
  Future<BatchResult> playNext(WidgetRef ref, List<Track> tracks) async {
    final player = ref.read(playerProvider.notifier);
    // 逆序逐个插入：每次插到当前曲目之后，最终顺序与选中顺序一致。
    for (final t in tracks.reversed) {
      await player.playNext(t);
    }
    return BatchResult(added: tracks.length, message: '已将 ${tracks.length} 首设为下一首播放');
  }
}

final batchOperationsProvider = Provider<BatchOperations>((ref) => const BatchOperations());

/// 曲目选择状态（长按进入多选）：选中的曲目 id 集合。
class SelectionNotifier extends Notifier<Set<int>> {
  @override
  Set<int> build() => const {};

  bool get active => state.isNotEmpty;

  void toggle(int id) {
    final next = {...state};
    if (!next.add(id)) next.remove(id);
    state = next;
  }

  void select(Iterable<int> ids) {
    state = {...state, for (final id in ids) if (id > 0) id};
  }

  void deselect(Iterable<int> ids) {
    final next = {...state}..removeAll(ids);
    state = next;
  }

  void selectAll(Iterable<Track> tracks) {
    state = {for (final t in tracks) if (t.id > 0) t.id};
  }

  /// 区间选择（选择模式下长按另一项）：把列表中“首个已选项”到 [targetId] 之间
  /// 的全部曲目勾选；若 [targetId] 已被选中则整段取消勾选，实现区间反选。
  void rangeToggle(List<Track> tracks, int targetId) {
    final targetIndex = tracks.indexWhere((t) => t.id == targetId);
    if (targetIndex < 0) return;
    final selectedIndices = <int>[
      for (var i = 0; i < tracks.length; i++)
        if (state.contains(tracks[i].id)) i,
    ];
    if (selectedIndices.isEmpty) {
      toggle(targetId);
      return;
    }
    final first = selectedIndices.first;
    final lo = first < targetIndex ? first : targetIndex;
    final hi = first < targetIndex ? targetIndex : first;
    final rangeIds = [
      for (var i = lo; i <= hi; i++)
        if (tracks[i].id > 0) tracks[i].id,
    ];
    final next = {...state};
    if (state.contains(targetId)) {
      next.removeAll(rangeIds);
    } else {
      next.addAll(rangeIds);
    }
    state = next;
  }

  void clear() => state = const {};
}

final selectionProvider =
    NotifierProvider<SelectionNotifier, Set<int>>(SelectionNotifier.new);

/// 把曲目 id 列表编码成字符串（设置项存储用）。
String encodeIdList(Iterable<int> ids) => jsonEncode(ids.toList());
