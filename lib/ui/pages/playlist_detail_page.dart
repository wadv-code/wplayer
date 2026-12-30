import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/track.dart';
import '../../state/library_provider.dart';
import '../../state/player_provider.dart';
import '../../state/playlist_provider.dart';
import '../../state/settings_provider.dart';
import '../widgets/album_tile.dart';
import '../widgets/brand_logo.dart';
import '../widgets/now_playing_route.dart';
import '../widgets/selection_host.dart';
import '../widgets/track_tile.dart';

/// 我的歌单详情页：查看曲目、移除曲目、向我的歌单添加曲目、点击曲目开始播放。
/// 支持长按多选（区间选择）、批量操作栏与单曲 ⋮ 菜单（含「从我的歌单移除」）。
class PlaylistDetailPage extends ConsumerStatefulWidget {
  const PlaylistDetailPage({super.key, required this.playlistId, required this.title});

  final int playlistId;
  final String title;

  @override
  ConsumerState<PlaylistDetailPage> createState() => _PlaylistDetailPageState();
}

class _PlaylistDetailPageState extends ConsumerState<PlaylistDetailPage> {
  final ScrollController _listScroll = ScrollController();

  @override
  void dispose() {
    _listScroll.dispose();
    super.dispose();
  }

  /// 定位到当前正在播放的曲目；若当前播放曲目不在本歌单中则不滚动。
  void _locateCurrent(List<Track> tracks) {
    final cur = ref.read(playerProvider).current;
    if (cur == null) return;
    final idx = tracks.indexWhere((t) => isSameTrack(t, cur));
    if (idx < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listScroll.hasClients) return;
      const duration = Duration(milliseconds: 260);
      const curve = Curves.easeOutCubic;
      final offset = idx * TrackListView.rowExtent;
      final max = _listScroll.position.maxScrollExtent;
      if (offset > max + 0.5) {
        // 列表尚未布局到目标项时，先滚到当前末尾触发重排，再滚到目标位置。
        _listScroll.animateTo(max, duration: duration, curve: curve).whenComplete(() {
          if (!mounted || !_listScroll.hasClients) return;
          final target = offset.clamp(0.0, _listScroll.position.maxScrollExtent).toDouble();
          _listScroll.animateTo(target, duration: duration, curve: curve);
        });
      } else {
        _listScroll.animateTo(offset, duration: duration, curve: curve);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final playlistId = widget.playlistId;
    final tracksAsync = ref.watch(playlistTracksProvider(playlistId));
    final tracks = tracksAsync.value ?? const <Track>[];
    final accent = ref.watch(accentColorProvider);
    final hasCurrent = ref.watch(playerProvider.select((s) => s.current != null));

    Future<void> removeFromPlaylist(Track t) async {
      await ref.read(playlistsProvider.notifier).removeTrack(playlistId, t.id);
    }

    return SelectionHost(
      tracks: tracks,
      onRemoveFromPlaylist: removeFromPlaylist,
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: '添加曲目',
            icon: const Icon(Icons.playlist_add),
            onPressed: () => _showAddTracks(context),
          ),
          IconButton(
            tooltip: '定位到正在播放',
            onPressed: hasCurrent && tracks.isNotEmpty
                ? () => _locateCurrent(tracks)
                : null,
            icon: Icon(
              Icons.my_location_rounded,
              size: 20,
              color: hasCurrent && tracks.isNotEmpty
                  ? accent
                  : context.appColors.textMuted,
            ),
          ),
        ],
      ),
      body: tracksAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Text(
            '读取我的歌单失败：$e',
            style: TextStyle(color: context.appColors.textSecondary),
          ),
        ),
        data: (tracks) {
          if (tracks.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandLogo(size: 68),
                  const SizedBox(height: 10),
                  Text(
                    '我的歌单为空',
                    style: TextStyle(color: context.appColors.textSecondary, fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '点击右上角按钮添加曲目',
                    style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => _showAddTracks(context),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('添加曲目'),
                    style: OutlinedButton.styleFrom(foregroundColor: accent),
                  ),
                ],
              ),
            );
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                child: Row(
                  children: [
                    Text(
                      '${tracks.length} 首曲目',
                      style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5),
                    ),
                    const Spacer(),
                    Text(
                      '长按歌曲可多选',
                      style: TextStyle(color: context.appColors.textMuted, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TrackListView(
                  controller: _listScroll,
                  tracks: tracks,
                  padding: const EdgeInsets.only(bottom: 16),
                  onRemoveFromPlaylist: removeFromPlaylist,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showAddTracks(BuildContext context) async {
    final playlistId = widget.playlistId;
    final selected = await showModalBottomSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.appColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => _AddTracksSheet(
        playlistId: playlistId,
        existing: ref.read(playlistTracksProvider(playlistId)).value ?? const [],
      ),
    );
    if (selected == null || selected.isEmpty || !context.mounted) return;
    final notifier = ref.read(playlistsProvider.notifier);
    var added = 0;
    for (final id in selected) {
      if (await notifier.addTrack(playlistId, id)) added++;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已添加 $added 首曲目')),
      );
    }
  }
}

/// 添加曲目底部弹层：列出曲库中尚未在我的歌单里的曲目，可搜索、按类型筛选并多选。
class _AddTracksSheet extends ConsumerStatefulWidget {
  const _AddTracksSheet({required this.playlistId, required this.existing});

  final int playlistId;
  final List<Track> existing;

  @override
  ConsumerState<_AddTracksSheet> createState() => _AddTracksSheetState();
}

class _AddTracksSheetState extends ConsumerState<_AddTracksSheet> {
  final Set<int> _selected = <int>{};
  final TextEditingController _searchController = TextEditingController();
  String _extension = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggle(int id, bool checked) {
    setState(() {
      if (checked) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final existingIds = {for (final t in widget.existing) t.id};
    final all = ref.watch(libraryProvider).value ?? const <Track>[];
    final candidates = [for (final t in all) if (!existingIds.contains(t.id)) t];
    final extensions = <String>{
      for (final t in candidates)
        if (t.extension.isNotEmpty) t.extension.toLowerCase(),
    }.toList()
      ..sort();
    final q = _searchController.text.trim().toLowerCase();
    final filtered = [
      for (final t in candidates)
        if ((_extension.isEmpty || t.extension.toLowerCase() == _extension) &&
            (q.isEmpty ||
                t.title.toLowerCase().contains(q) ||
                t.artist.toLowerCase().contains(q) ||
                t.album.toLowerCase().contains(q)))
          t,
    ];
    final accent = ref.watch(accentColorProvider);
    final membership =
        ref.watch(playlistMembershipProvider).value ?? const <int, List<String>>{};
    final allFilteredSelected =
        filtered.isNotEmpty && filtered.every((t) => _selected.contains(t.id));

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '添加到我的歌单',
                      style: TextStyle(
                        color: context.appColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(_selected.toList()),
                    child: Text('添加 (${_selected.length})'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: TextField(
                controller: _searchController,
                showCursor: false,
                onChanged: (_) => setState(() {}),
                style: TextStyle(color: context.appColors.textPrimary, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: '搜索歌曲 / 歌手 / 专辑',
                  hintStyle: TextStyle(color: context.appColors.textMuted, fontSize: 12.5),
                  prefixIcon: Icon(Icons.search, size: 18, color: context.appColors.textSecondary),
                  prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          icon: Icon(Icons.close, size: 16, color: context.appColors.textSecondary),
                          onPressed: () {
                            _searchController.clear();
                            setState(() {});
                          },
                        ),
                  isDense: true,
                  filled: true,
                  fillColor: context.appColors.surfaceHigh,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  _AddFilterChip(
                    label: '全部类型',
                    selected: _extension.isEmpty,
                    accent: accent,
                    onTap: () => setState(() => _extension = ''),
                  ),
                  for (final ext in extensions)
                    _AddFilterChip(
                      label: ext.toUpperCase(),
                      selected: _extension == ext,
                      accent: accent,
                      onTap: () => setState(() => _extension = _extension == ext ? '' : ext),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 6, 2),
              child: Row(
                children: [
                  Text(
                    '共 ${filtered.length} 首',
                    style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: filtered.isEmpty
                        ? null
                        : () {
                            setState(() {
                              if (allFilteredSelected) {
                                for (final t in filtered) {
                                  _selected.remove(t.id);
                                }
                              } else {
                                for (final t in filtered) {
                                  _selected.add(t.id);
                                }
                              }
                            });
                          },
                    child: Text(allFilteredSelected ? '取消全选' : '全选当前'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        candidates.isEmpty ? '曲库中没有可添加的曲目' : '没有匹配的曲目',
                        style: TextStyle(color: context.appColors.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 12),
                      itemCount: filtered.length,
                      itemExtent: kTrackRowHeight,
                      itemBuilder: (context, i) {
                        final t = filtered[i];
                        final checked = _selected.contains(t.id);
                        final names = membership[t.id] ?? const <String>[];
                        final hint =
                            names.isEmpty ? '未加入歌单' : '已加入：${names.join('、')}';
                        return InkWell(
                          onTap: () => _toggle(t.id, !checked),
                          child: SizedBox(
                            height: kTrackRowHeight,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 14, right: 4),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          t.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: context.appColors.textPrimary,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          t.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: context.appColors.textSecondary,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  // 勾选框左侧的小字提示：该曲目已加入哪些我的歌单（不限制勾选）。
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 120),
                                    child: Tooltip(
                                      message: hint,
                                      child: Text(
                                        hint,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          color: names.isEmpty
                                              ? context.appColors.textMuted
                                              : accent,
                                          fontSize: 10.5,
                                          fontWeight: names.isEmpty
                                              ? FontWeight.w400
                                              : FontWeight.w500,
                                          height: 1.2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Checkbox(
                                    value: checked,
                                    activeColor: accent,
                                    visualDensity: VisualDensity.compact,
                                    onChanged: (v) => _toggle(t.id, v == true),
                                  ),
                                ],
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

/// 添加歌曲弹层里的类型筛选胶囊。
class _AddFilterChip extends StatelessWidget {
  const _AddFilterChip({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Center(
        child: Material(
          color: selected
              ? accent.withValues(alpha: 0.22)
              : context.appColors.surfaceHigh.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 4),
              child: Text(
                label,
                style: TextStyle(
                  color: selected ? accent : context.appColors.textSecondary,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
