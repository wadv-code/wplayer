import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/repositories/library_scanner.dart'
    show ScanFailure, ScanResult, ScanSuccess, resolveTrackArtwork;
import '../../domain/models/track.dart';
import '../../state/batch_provider.dart';
import '../../state/library_provider.dart';
import '../../state/player_provider.dart';
import '../../state/playlist_provider.dart';
import '../../state/recent_provider.dart';
import '../../state/search_provider.dart';
import '../../state/settings_provider.dart';
import '../../state/update_provider.dart';
import '../widgets/album_tile.dart';
import '../widgets/brand_logo.dart';
import '../widgets/common_dialogs.dart';
import '../widgets/mini_player.dart';
import '../widgets/now_playing_route.dart';
import '../widgets/play_queue_list.dart';
import '../widgets/playing_bars.dart';
import '../widgets/track_actions_ui.dart';
import '../widgets/top_bar_clear_button.dart';
import '../widgets/track_tile.dart';
import '../widgets/update_dialog.dart';
import 'album_detail_page.dart';
import 'artist_detail_page.dart';
import 'playlist_detail_page.dart';
import 'settings_page.dart';

/// 首次进入且曲库为空时是否自动请求权限并扫描。
///
/// 默认在 Android 真机上开启（[kAutoScanOnEmptyLibrary]，测试进程 `flutter test` 下默认关闭，
/// 避免 widget 测试因等待原生通道而停在加载态）；需要验证自动扫描的测试可 override 为 true。
final autoScanOnEmptyLibraryProvider = Provider<bool>((ref) => kAutoScanOnEmptyLibrary);

/// 测试环境（`flutter test` 会设置 FLUTTER_TEST=true）默认关闭自动扫描。
final bool kAutoScanOnEmptyLibrary = !Platform.environment.containsKey('FLUTTER_TEST');

/// 启动后是否自动静默检查更新（测试环境关闭，避免真实网络请求与延时任务）。
final autoCheckUpdateProvider = Provider<bool>(
  (ref) => !Platform.environment.containsKey('FLUTTER_TEST'),
);

/// 曲库页子视图：歌曲列表 / 专辑网格 / 歌手列表。
enum _LibrarySection { songs, albums, artists }

/// 我的歌单排序方式。
enum _PlaylistSort {
  recent('默认排序'),
  name('按名称'),
  count('按曲目数');

  const _PlaylistSort(this.label);
  final String label;
}

/// 列表底部给悬浮 Dock 预留的滚动空间。
const double _kDockReserve = 122;

/// 曲库当前子标签（歌曲/专辑/歌手）的持久化 key。
const String _kSettingLibrarySection = 'ui.librarySection';

/// 首页：顶部栏 + 曲库/我的歌单/最近播放/设置 4 Tab + 一体化悬浮 Dock。
///
/// - 顶部栏只保留标题 + 搜索图标 + 排序 + 更多（曲库），点击搜索展开搜索栏；
/// - Dock 内含迷你播放条 + 4 Tab 导航，滚动隐藏/停止约 1s 滑回；多选时滑出、滑入批量操作栏；
/// - 曲库：歌曲 / 专辑（双列大封面）/ 歌手（圆形头像）；
/// - 我的歌单：左侧 2×2 拼贴封面卡片 + 名称 + `N 首 · 总时长`；
/// - 多选：长按歌曲进入，行尾圆形勾选 + 高亮，区间选择，全部曲目列表支持。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  int _tab = 0;
  _LibrarySection _section = _LibrarySection.songs;
  _PlaylistSort _playlistSort = _PlaylistSort.recent;

  String? _busyLabel;
  bool _autoScanTried = false;

  final ScrollController _libraryScroll = ScrollController();
  final ScrollController _albumsScroll = ScrollController();
  final ScrollController _artistsScroll = ScrollController();
  final ScrollController _queueScroll = ScrollController();
  final ScrollController _recentScroll = ScrollController();
  late final PageController _sectionPageController = PageController();

  /// 专辑网格的单元格行高（含垂直间距），由网格布局按实际宽度测量，
  /// 供 [_locateCurrent] 计算滚动偏移使用。
  double _albumRowExtent = 0;

  /// 程序化切换标签动画进行中记录的页码，避免 onPageChanged 经过中间页时抖动。
  int? _sectionTarget;

  bool _searchOpen = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  bool _dockHidden = false;
  Timer? _dockStopTimer;

  @override
  void initState() {
    super.initState();
    _libraryScroll.addListener(_onLibraryScroll);
    unawaited(_restoreSection());
    // 启动后先清理源文件已不存在的曲目，再恢复上次的播放队列与进度（不自动开始播放）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_bootstrapStartup());
        unawaited(_checkUpdateOnStartup());
      }
    });
  }

  /// 启动约 3 秒后静默检查更新；检查失败不打扰用户。
  Future<void> _checkUpdateOnStartup() async {
    if (!ref.read(autoCheckUpdateProvider)) return;
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    await ref.read(updateProxyProvider.notifier).ensureLoaded();
    if (!mounted) return;
    final service = ref.read(updateServiceProvider);
    try {
      final info = await service.check();
      if (info == null || !mounted) return;
      await showUpdateDialog(
        context,
        service,
        info,
        accent: ref.read(accentColorProvider),
      );
    } catch (_) {
      // 静默失败：下次启动或手动检查更新时再提示。
    }
  }

  Future<void> _bootstrapStartup() async {
    try {
      final removed = await ref.read(libraryProvider.notifier).pruneMissingFiles();
      if (!mounted) return;
      if (removed > 0) {
        await Future.wait([
          ref.read(playlistsProvider.notifier).refresh(),
          ref.read(recentPlaysProvider.notifier).refresh(),
        ]);
      }
    } catch (_) {
      // 校验失败不影响正常启动与播放会话恢复。
    }
    if (!mounted) return;
    await ref.read(playerProvider.notifier).restoreLastSession();
  }

  @override
  void dispose() {
    _dockStopTimer?.cancel();
    _libraryScroll.removeListener(_onLibraryScroll);
    _libraryScroll.dispose();
    _albumsScroll.dispose();
    _artistsScroll.dispose();
    _queueScroll.dispose();
    _recentScroll.dispose();
    _sectionPageController.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _restoreSection() async {
    try {
      final raw = await ref.read(settingsStoreProvider).read(_kSettingLibrarySection);
      if (!mounted || raw == null) return;
      final s = _LibrarySection.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => _LibrarySection.songs,
      );
      if (s.index == _section.index) return;
      setState(() => _section = s);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _sectionPageController.hasClients) {
          _sectionPageController.jumpToPage(s.index);
        }
      });
    } catch (_) {
      // 读取失败保持默认「歌曲」标签。
    }
  }

  void _persistSection(_LibrarySection s) {
    unawaited(
      ref.read(settingsStoreProvider).write(_kSettingLibrarySection, s.name).catchError((_) {}),
    );
  }

  void _selectSection(_LibrarySection s) {
    if (_section == s) return;
    ref.read(selectionProvider.notifier).clear();
    setState(() {
      _section = s;
      _sectionTarget = s.index;
    });
    _persistSection(s);
    if (!_sectionPageController.hasClients) {
      _sectionTarget = null;
      return;
    }
    _sectionPageController
        .animateToPage(
          s.index,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
      if (mounted && _sectionTarget == s.index) {
        setState(() => _sectionTarget = null);
      }
    });
  }

  void _onSectionPageChanged(int index) {
    if (_sectionTarget != null) return;
    final s = _LibrarySection.values[index.clamp(0, _LibrarySection.values.length - 1)];
    if (_section == s) return;
    ref.read(selectionProvider.notifier).clear();
    setState(() => _section = s);
    _persistSection(s);
  }

  void _scrollToOffset(ScrollController controller, double offset) {
    if (!controller.hasClients) return;
    const duration = Duration(milliseconds: 260);
    const curve = Curves.easeOutCubic;
    final max = controller.position.maxScrollExtent;
    if (offset > max + 0.5) {
      // 分页刚加载完时，Sliver 可能跳过布局导致最大滚动范围尚未更新：
      // 先滚到当前末尾触发重排，再滚到目标位置（clamp 到最新范围）。
      controller.animateTo(max, duration: duration, curve: curve).whenComplete(() {
        if (!mounted || !controller.hasClients) return;
        final target = offset.clamp(0.0, controller.position.maxScrollExtent).toDouble();
        controller.animateTo(target, duration: duration, curve: curve);
      });
    } else {
      controller.animateTo(offset, duration: duration, curve: curve);
    }
  }

  /// 定位到当前正在播放的歌曲 / 专辑 / 歌手（按当前子标签）。
  void _locateCurrent() {
    final cur = ref.read(playerProvider).current;
    if (cur == null) return;
    switch (_section) {
      case _LibrarySection.songs:
        final filter = ref.read(libraryFilterProvider);
        final sort = ref.read(librarySortProvider);
        final hasFilter = filter.isActive || sort != LibrarySortMode.defaultOrder;
        List<Track> list;
        if (hasFilter) {
          list = ref.read(filteredLibraryProvider);
        } else {
          final paging = ref.read(libraryPagingProvider.notifier);
          var page = ref.read(libraryPagingProvider);
          while (!page.tracks.any((t) => isSameTrack(t, cur)) && page.hasMore) {
            paging.loadMore();
            page = ref.read(libraryPagingProvider);
          }
          list = page.tracks;
        }
        final idx = list.indexWhere((t) => isSameTrack(t, cur));
        if (idx < 0) return;
        final offset = idx * TrackListView.rowExtent;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _scrollToOffset(_libraryScroll, offset);
        });
      case _LibrarySection.albums:
        final q = ref.read(libraryFilterProvider).query.trim().toLowerCase();
        final all = ref.read(albumGroupsProvider);
        final filtered = q.isEmpty ? all : [for (final g in all) if (_albumMatches(g, q)) g];
        final albums = _sortAlbums(filtered, ref.read(librarySortProvider));
        final idx = albums.indexWhere(
          (g) => g.tracks.any((t) => isSameTrack(t, cur)),
        );
        if (idx < 0) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_albumsScroll.hasClients) return;
          var rowExtent = _albumRowExtent;
          if (rowExtent <= 0) {
            final screenW = MediaQuery.sizeOf(context).width;
            final gridW = screenW < 560 ? screenW : 560.0;
            final contentW = (gridW - 20).clamp(0.0, double.infinity);
            final cellW = ((contentW - 10) / 2).clamp(1.0, double.infinity);
            rowExtent = cellW / 0.8 + 12;
          }
          _scrollToOffset(_albumsScroll, 4 + (idx ~/ 2) * rowExtent);
        });
      case _LibrarySection.artists:
        final q = ref.read(libraryFilterProvider).query.trim().toLowerCase();
        final all = ref.read(artistGroupsProvider);
        final artists =
            q.isEmpty ? all : [for (final g in all) if (g.name.toLowerCase().contains(q)) g];
        final idx = artists.indexWhere(
          (g) => g.tracks.any((t) => isSameTrack(t, cur)),
        );
        if (idx < 0) return;
        final offset = 2 + idx * 54.0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _scrollToOffset(_artistsScroll, offset);
        });
    }
  }

  /// 定位到最近播放列表中的当前正在播放曲目。
  void _locateRecent() {
    final cur = ref.read(playerProvider).current;
    if (cur == null) return;
    final tracks = ref.read(recentPlaysProvider).value ?? const <Track>[];
    final idx = tracks.indexWhere((t) => isSameTrack(t, cur));
    if (idx < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToOffset(_recentScroll, idx * TrackListView.rowExtent);
    });
  }

  void _onLibraryScroll() {
    if (!_libraryScroll.hasClients) return;
    final p = _libraryScroll.position;
    if (p.pixels >= p.maxScrollExtent - 400) {
      ref.read(libraryPagingProvider.notifier).loadMore();
    }
  }

  // -------------------------------------------------------------------------
  // Dock 滚动隐藏 / 滑回
  // -------------------------------------------------------------------------

  void _setDockHidden(bool hidden) {
    if (!mounted) return;
    if (ref.read(selectionProvider).isNotEmpty) hidden = false;
    if (_dockHidden == hidden) return;
    setState(() => _dockHidden = hidden);
  }

  void _scheduleDockShow() {
    _dockStopTimer?.cancel();
    _dockStopTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) _setDockHidden(false);
    });
  }

  bool _onScrollNotification(ScrollNotification n) {
    // 曲库三标签 PageView 的横向滑动不应触发 Dock 隐藏/显示逻辑。
    if (n.metrics.axis != Axis.vertical) return false;
    if (ref.read(selectionProvider).isNotEmpty) {
      _dockStopTimer?.cancel();
      _setDockHidden(false);
      return false;
    }
    final m = n.metrics;
    // 内容不足一屏时始终显示 Dock。
    if (!m.hasContentDimensions || m.maxScrollExtent <= 8) {
      _dockStopTimer?.cancel();
      _setDockHidden(false);
      return false;
    }
    if (n is ScrollStartNotification) {
      _dockStopTimer?.cancel();
    } else if (n is UserScrollNotification) {
      if (n.direction == ScrollDirection.reverse) {
        _dockStopTimer?.cancel();
        _setDockHidden(true);
      } else if (n.direction == ScrollDirection.forward) {
        _dockStopTimer?.cancel();
        _setDockHidden(false);
      } else if (n.direction == ScrollDirection.idle) {
        _scheduleDockShow();
      }
    } else if (n is ScrollUpdateNotification) {
      if (m.pixels <= 6 || m.pixels >= m.maxScrollExtent - 6) {
        _dockStopTimer?.cancel();
        _setDockHidden(false);
      } else if (n.dragDetails != null) {
        final dy = n.scrollDelta ?? 0;
        if (dy > 2) {
          _setDockHidden(true);
        } else if (dy < -2) {
          _setDockHidden(false);
        }
      }
    } else if (n is OverscrollNotification) {
      if (m.pixels <= 6 || m.pixels >= m.maxScrollExtent - 6) {
        _dockStopTimer?.cancel();
        _setDockHidden(false);
      }
    } else if (n is ScrollEndNotification) {
      _scheduleDockShow();
    }
    return false;
  }

  // -------------------------------------------------------------------------
  // 打开 / 跳转
  // -------------------------------------------------------------------------

  void _openNowPlaying() => openNowPlaying(context);

  Future<void> _removeFromRecent(List<Track> tracks) async {
    await ref.read(recentPlaysProvider.notifier).removeTracks(tracks.map((t) => t.id));
  }

  Future<void> _createPlaylist() async {
    final name = await promptPlaylistName(context, title: '新建我的歌单', confirm: '创建');
    if (name == null || name.trim().isEmpty) return;
    await ref.read(playlistsProvider.notifier).create(name.trim());
  }

  void _onTabSelected(int i) {
    if (i == _tab) return;
    _dockStopTimer?.cancel();
    ref.read(selectionProvider.notifier).clear();
    setState(() {
      _tab = i;
      _dockHidden = false;
      if (i != 0) _searchFocus.unfocus();
    });
  }

  void _onSectionChanged(_LibrarySection s) => _selectSection(s);

  // -------------------------------------------------------------------------
  // 扫描 / 添加
  // -------------------------------------------------------------------------

  void _maybeAutoScan(List<Track> tracks) {
    if (_autoScanTried || tracks.isNotEmpty) return;
    _autoScanTried = true;
    if (!ref.read(autoScanOnEmptyLibraryProvider)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _busyLabel != null) return;
      unawaited(_scanMedia());
    });
  }

  Future<void> _runBusy<T>(String label, Future<T> Function() task) async {
    if (_busyLabel != null) return;
    setState(() => _busyLabel = label);
    try {
      await task();
    } catch (_) {
      if (mounted) _showSnack('扫描失败，请重试或改用“添加歌曲”选择文件夹。');
    } finally {
      if (mounted) setState(() => _busyLabel = null);
    }
  }

  Future<void> _scanMedia() => _runBusy('正在扫描本地音乐…', () async {
        final result = await ref.read(libraryProvider.notifier).scanAll();
        if (!mounted) return;
        await _handleScanResult(result);
      });

  Future<void> _addFolder() => _runBusy('正在读取所选文件夹…', () async {
        final result = await ref.read(libraryProvider.notifier).pickFolder();
        if (!mounted) return;
        _handleAddResult(
          result,
          emptyHint: '所选文件夹中没有找到支持的音频文件（mp3 / flac / m4a / aac / ogg / opus / wav / wma / ape）',
        );
      });

  Future<void> _addFiles() => _runBusy('正在读取所选音频文件…', () async {
        final result = await ref.read(libraryProvider.notifier).pickFiles();
        if (!mounted) return;
        _handleAddResult(result, emptyHint: '所选文件中没有可入库的音频');
      });

  void _showSnack(String message, {SnackBarAction? action}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message), action: action));
  }

  Future<void> _handleScanResult(ScanResult result) async {
    switch (result) {
      case ScanSuccess(:final count) when count > 0:
        _showSnack('已扫描 $count 首曲目');
      case ScanSuccess():
        _showSnack('扫描完成，但没有找到音乐。可点「添加歌曲」选择文件夹（如 QQ / 微信下载目录），或把歌曲复制到 Music 目录后重试。');
      case ScanFailure():
        _showSnack(
          '${result.reason}。',
          action: SnackBarAction(
            label: '去设置',
            onPressed: () => ref.read(libraryProvider.notifier).openAppSettings(),
          ),
        );
    }
  }

  void _handleAddResult(AddSongsResult result, {required String emptyHint}) {
    switch (result) {
      case AddSongsCanceled():
        break;
      case AddSongsSuccess(:final count) when count > 0:
        _showSnack('已添加 $count 首曲目');
      case AddSongsSuccess():
        _showSnack(emptyHint);
      case AddSongsFailure(:final message):
        _showSnack(message);
    }
  }

  // -------------------------------------------------------------------------
  // 搜索
  // -------------------------------------------------------------------------

  void _openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchController.clear();
    ref.read(libraryFilterProvider.notifier).setQuery('');
    _searchFocus.unfocus();
    setState(() => _searchOpen = false);
  }

  void _clearSearch() {
    _searchController.clear();
    ref.read(libraryFilterProvider.notifier).setQuery('');
  }

  void _onSearchChanged(String value) {
    ref.read(libraryFilterProvider.notifier).setQuery(value);
  }

  void _applyHistoryTerm(String term) {
    _searchController.text = term;
    _searchController.selection = TextSelection.collapsed(offset: term.length);
    ref.read(libraryFilterProvider.notifier).setQuery(term);
    if (_section != _LibrarySection.songs) {
      _selectSection(_LibrarySection.songs);
    }
  }

  void _submitSearch(String term) {
    final t = term.trim();
    if (t.isEmpty) return;
    unawaited(ref.read(searchHistoryProvider.notifier).add(t));
  }

  // -------------------------------------------------------------------------
  // 多选
  // -------------------------------------------------------------------------

  List<Track> _selectableTracks() {
    if (_tab == 0 && _section == _LibrarySection.songs) {
      return ref.read(filteredLibraryProvider);
    }
    if (_tab == 3) {
      return ref.read(recentPlaysProvider).value ?? const <Track>[];
    }
    return const <Track>[];
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(accentColorProvider);
    final selection = ref.watch(selectionProvider);
    final selecting = selection.isNotEmpty;
    ref.listen(libraryProvider, (_, next) {
      final tracks = next.value;
      if (tracks != null) _maybeAutoScan(tracks);
    });
    // 搜索/筛选条件变化时清空选择，避免选中隐藏项。
    ref.listen(libraryFilterProvider, (_, _) {
      if (ref.read(selectionProvider).isNotEmpty) {
        ref.read(selectionProvider.notifier).clear();
      }
    });

    final busy = _busyLabel != null;
    final selectable = selecting ? _selectableTracks() : const <Track>[];
    final selectedTracks = [
      for (final t in selectable)
        if (selection.contains(t.id)) t,
    ];
    final allSelected = selectable.isNotEmpty &&
        selectable.every((t) => selection.contains(t.id));

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && ref.read(selectionProvider).isNotEmpty) {
          ref.read(selectionProvider.notifier).clear();
        }
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Column(
                children: [
                  _buildTopBar(
                    accent: accent,
                    selection: selection,
                    selecting: selecting,
                    allSelected: allSelected,
                    busy: busy,
                  ),
                  if (busy) _buildBusyBar(),
                  Expanded(
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _onScrollNotification,
                      child: _buildTabContent(accent, busy),
                    ),
                  ),
                ],
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.only(bottom: 8),
                  child: AnimatedSlide(
                    offset: (!selecting && _dockHidden) ? const Offset(0, 1.35) : Offset.zero,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.22),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                      child: selecting
                          ? BatchActionBar(
                              key: const ValueKey('batch-bar'),
                              tracks: selectedTracks,
                              onRemoveFromRecent: _tab == 3 ? _removeFromRecent : null,
                            )
                          : AppDock(
                              key: const ValueKey('app-dock'),
                              selectedIndex: _tab,
                              onSelectTab: _onTabSelected,
                              onOpen: _openNowPlaying,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBusyBar() {
    return Container(
      width: double.infinity,
      color: context.appColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 2, color: context.appColors.accent),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _busyLabel!,
              style: TextStyle(color: context.appColors.accent, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar({
    required Color accent,
    required Set<int> selection,
    required bool selecting,
    required bool allSelected,
    required bool busy,
  }) {
    if (selecting) {
      return SizedBox(
        height: 44,
        child: Row(
          children: [
            IconButton(
              tooltip: '取消选择',
              icon: Icon(Icons.close_rounded, color: context.appColors.textPrimary, size: 20),
              onPressed: () => ref.read(selectionProvider.notifier).clear(),
            ),
            Expanded(
              child: Text(
                '已选 ${selection.length} 首',
                style: TextStyle(
                  color: context.appColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                final tracks = _selectableTracks();
                final sel = ref.read(selectionProvider.notifier);
                if (allSelected) {
                  sel.clear();
                } else {
                  sel.selectAll(tracks);
                }
              },
              child: Text(allSelected ? '取消全选' : '全选'),
            ),
            const SizedBox(width: 6),
          ],
        ),
      );
    }

    final title = switch (_tab) {
      0 => '曲库',
      1 => '我的歌单',
      2 => '播放列表',
      3 => '最近播放',
      _ => '设置',
    };

    if (_tab == 0 && _searchOpen) {
      return SizedBox(
        height: 44,
        child: Row(
          children: [
            IconButton(
              tooltip: '关闭搜索',
              icon: Icon(Icons.arrow_back_rounded, color: context.appColors.textPrimary, size: 20),
              onPressed: _closeSearch,
            ),
            Expanded(
              child: TextField(
                controller: _searchController,
                focusNode: _searchFocus,
                textInputAction: TextInputAction.search,
                // 不主动显示光标：避免无键盘（桌面/测试）时 EditableText 的光标闪烁计时器让动画永不停止。
                showCursor: false,
                style: TextStyle(color: context.appColors.textPrimary, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: '搜索歌曲 / 歌手 / 专辑 / 流派 / 年份 / 文件名',
                  hintStyle: TextStyle(color: context.appColors.textMuted, fontSize: 12.5),
                  prefixIcon: Icon(Icons.search, color: context.appColors.textSecondary, size: 18),
                  prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _searchController,
                    builder: (context, value, _) => value.text.isEmpty
                        ? const SizedBox.shrink()
                        : IconButton(
                            tooltip: '清除搜索',
                            icon: Icon(Icons.close, size: 16, color: context.appColors.textSecondary),
                            onPressed: _clearSearch,
                          ),
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: context.appColors.surfaceHigh,
                  contentPadding: const EdgeInsets.symmetric(vertical: 7),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: accent.withValues(alpha: 0.55)),
                  ),
                ),
                onChanged: _onSearchChanged,
                onSubmitted: _submitSearch,
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      );
    }

    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.only(left: 14, right: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: context.appColors.textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            if (_tab == 0) ...[
              IconButton(
                tooltip: '搜索',
                icon: Icon(Icons.search_rounded, color: context.appColors.textPrimary, size: 22),
                onPressed: _openSearch,
              ),
              _SortButton(accent: accent),
              _LibraryMoreButton(
                accent: accent,
                busy: busy,
                onAddFolder: _addFolder,
                onAddFiles: _addFiles,
                onScan: _scanMedia,
              ),
            ] else if (_tab == 1) ...[
              IconButton(
                tooltip: '新建我的歌单',
                icon: Icon(Icons.add_rounded, color: accent, size: 23),
                onPressed: _createPlaylist,
              ),
              PopupMenuButton<String>(
                tooltip: '我的歌单排序与更多',
                color: context.appColors.surfaceHigh,
                padding: EdgeInsets.zero,
                iconSize: 22,
                icon: Icon(Icons.more_vert_rounded, color: context.appColors.textPrimary),
                onSelected: (value) {
                  switch (value) {
                    case 'new':
                      _createPlaylist();
                    case 'sort:recent':
                      setState(() => _playlistSort = _PlaylistSort.recent);
                    case 'sort:name':
                      setState(() => _playlistSort = _PlaylistSort.name);
                    case 'sort:count':
                      setState(() => _playlistSort = _PlaylistSort.count);
                  }
                },
                itemBuilder: (_) => [
                  for (final s in _PlaylistSort.values)
                    PopupMenuItem<String>(
                      value: 'sort:${s.name}',
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.label,
                              style: TextStyle(
                                color: s == _playlistSort ? accent : context.appColors.textPrimary,
                              ),
                            ),
                          ),
                          if (s == _playlistSort) Icon(Icons.check, size: 18, color: accent),
                        ],
                      ),
                    ),
                  const PopupMenuDivider(),
                  PopupMenuItem<String>(
                    value: 'new',
                    child: Text('新建我的歌单', style: TextStyle(color: context.appColors.textPrimary)),
                  ),
                ],
              ),
            ] else if (_tab == 2) ...[
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PlayQueueLocateButton(controller: _queueScroll),
                    const SizedBox(width: 8),
                    const PlayQueueClearButton(),
                  ],
                ),
              ),
            ] else if (_tab == 3) ...[
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _RecentLocateButton(onLocate: _locateRecent),
                    const SizedBox(width: 8),
                    const _RecentClearButton(),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTabContent(Color accent, bool busy) {
    switch (_tab) {
      case 0:
        return _buildLibrary(accent, busy);
      case 1:
        return _PlaylistsTab(
          sort: _playlistSort,
          onCreate: _createPlaylist,
        );
      case 2:
        return _PlayQueueTab(scrollController: _queueScroll);
      case 3:
        return _RecentTab(scrollController: _recentScroll);
      default:
        return const SettingsPage(embedded: true);
    }
  }

  Widget _buildLibrary(Color accent, bool busy) {
    final library = ref.watch(libraryProvider);
    return library.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Text('读取曲库失败：$e', style: TextStyle(color: context.appColors.textSecondary)),
      ),
      data: (tracks) {
        if (tracks.isEmpty) {
          return _EmptyLibraryView(
            busy: busy,
            onAddFolder: _addFolder,
            onAddFiles: _addFiles,
            onScan: _scanMedia,
          );
        }
        final filtered = ref.watch(filteredLibraryProvider);
        final filter = ref.watch(libraryFilterProvider);
        final sort = ref.watch(librarySortProvider);
        final q = filter.query.trim().toLowerCase();
        final hasFilter = filter.isActive || sort != LibrarySortMode.defaultOrder;
        return Column(
          children: [
            _SectionTabs(
              section: _section,
              onChanged: _onSectionChanged,
              onLocate: _locateCurrent,
            ),
            Expanded(
              child: PageView(
                controller: _sectionPageController,
                allowImplicitScrolling: true,
                onPageChanged: _onSectionPageChanged,
                children: [
                  _KeepAlivePage(
                    child: Column(
                      children: [
                        const _FormatChipsRow(),
                        if (!filter.isActive && ref.watch(searchHistoryProvider).isNotEmpty)
                          _SearchHistoryRow(onApply: _applyHistoryTerm),
                        const Divider(height: 1),
                        Expanded(
                          child: _SongsList(
                            scrollController: _libraryScroll,
                            tracks: filtered,
                            hasFilter: hasFilter,
                            onClearFilter: () {
                              ref.read(libraryFilterProvider.notifier).clear();
                              _searchController.clear();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  _KeepAlivePage(
                    child: Column(
                      children: [
                        if (q.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                            child: Row(
                              children: [
                                Text(
                                  '匹配到 ${ref.watch(albumGroupsProvider).where((g) => _albumMatches(g, q)).length} 张专辑',
                                  style: TextStyle(color: context.appColors.textMuted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        const Divider(height: 1),
                        Expanded(
                          child: _AlbumsGrid(
                            query: filter.query,
                            scrollController: _albumsScroll,
                            onRowExtent: (v) => _albumRowExtent = v,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _KeepAlivePage(
                    child: Column(
                      children: [
                        if (q.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                            child: Row(
                              children: [
                                Text(
                                  '匹配到 ${ref.watch(artistGroupsProvider).where((g) => g.name.toLowerCase().contains(q)).length} 位歌手',
                                  style: TextStyle(color: context.appColors.textMuted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        const Divider(height: 1),
                        Expanded(
                          child: _ArtistsList(
                            query: filter.query,
                            scrollController: _artistsScroll,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 曲库顶部“排序方式”菜单。
class _SortButton extends ConsumerWidget {
  const _SortButton({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(librarySortProvider);
    return PopupMenuButton<LibrarySortMode>(
      tooltip: '排序方式',
      color: context.appColors.surfaceHigh,
      initialValue: sort,
      padding: EdgeInsets.zero,
      iconSize: 22,
      onSelected: (mode) => ref.read(librarySortProvider.notifier).setMode(mode),
      icon: Icon(
        Icons.sort_rounded,
        color: sort == LibrarySortMode.defaultOrder ? context.appColors.textPrimary : accent,
      ),
      itemBuilder: (_) => [
        for (final mode in LibrarySortMode.values)
          PopupMenuItem<LibrarySortMode>(
            value: mode,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    mode.label,
                    style: TextStyle(
                      color: mode == sort ? accent : context.appColors.textPrimary,
                    ),
                  ),
                ),
                if (mode == sort) Icon(Icons.check, size: 18, color: accent),
              ],
            ),
          ),
      ],
    );
  }
}

/// 曲库顶部“更多”菜单：只保留曲库相关（添加文件夹 / 添加文件 / 扫描本地音乐）。
class _LibraryMoreButton extends StatelessWidget {
  const _LibraryMoreButton({
    required this.accent,
    required this.busy,
    required this.onAddFolder,
    required this.onAddFiles,
    required this.onScan,
  });

  final Color accent;
  final bool busy;
  final VoidCallback onAddFolder;
  final VoidCallback onAddFiles;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '更多',
      color: context.appColors.surfaceHigh,
      padding: EdgeInsets.zero,
      iconSize: 22,
      enabled: !busy,
      icon: Icon(Icons.more_vert_rounded, color: context.appColors.textPrimary),
      onSelected: (action) {
        if (busy) return;
        switch (action) {
          case 'folder':
            onAddFolder();
          case 'files':
            onAddFiles();
          case 'scan':
            onScan();
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          value: 'folder',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.create_new_folder_outlined, color: accent),
            title: Text('添加文件夹（推荐）',
                style: TextStyle(color: context.appColors.textPrimary, fontSize: 14)),
            subtitle: Text('选择 QQ / 微信 / 浏览器下载目录等',
                style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5)),
          ),
        ),
        PopupMenuItem<String>(
          value: 'files',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.audio_file_outlined, color: context.appColors.accent),
            title: Text('添加文件', style: TextStyle(color: context.appColors.textPrimary, fontSize: 14)),
            subtitle: Text('从文件选择器多选音频',
                style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5)),
          ),
        ),
        PopupMenuItem<String>(
          value: 'scan',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.refresh_rounded, color: context.appColors.accent),
            title: Text('扫描本地音乐',
                style: TextStyle(color: context.appColors.textPrimary, fontSize: 14)),
            subtitle: Text('重新扫描系统媒体库与已授权文件夹',
                style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5)),
          ),
        ),
      ],
    );
  }
}

/// 让 PageView 内的三个曲库子页保持状态与滚动位置。
class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// 曲库子视图切换（歌曲 / 专辑 / 歌手）+ 右侧定位当前播放项按钮。
class _SectionTabs extends ConsumerWidget {
  const _SectionTabs({
    required this.section,
    required this.onChanged,
    required this.onLocate,
  });

  final _LibrarySection section;
  final ValueChanged<_LibrarySection> onChanged;
  final VoidCallback onLocate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentColorProvider);
    final hasCurrent = ref.watch(playerProvider.select((s) => s.current != null));
    return SizedBox(
      height: 34,
      child: Padding(
        padding: const EdgeInsets.only(left: 6, right: 4),
        child: Row(
          children: [
            for (final s in _LibrarySection.values)
              Padding(
                padding: const EdgeInsets.only(right: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => onChanged(s),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: section == s ? accent : Colors.transparent,
                          width: 2.2,
                        ),
                      ),
                    ),
                    child: Text(
                      switch (s) {
                        _LibrarySection.songs => '歌曲',
                        _LibrarySection.albums => '专辑',
                        _LibrarySection.artists => '歌手',
                      },
                      style: TextStyle(
                        color: section == s ? context.appColors.textPrimary : context.appColors.textSecondary,
                        fontSize: 13.5,
                        fontWeight: section == s ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: IconButton(
                tooltip: '定位到正在播放',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                onPressed: hasCurrent ? onLocate : null,
                icon: Icon(
                  Icons.my_location_rounded,
                  size: 19,
                  color: hasCurrent ? accent : context.appColors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 按文件类型筛选（全部 + 曲库出现过的扩展名）。
class _FormatChipsRow extends ConsumerWidget {
  const _FormatChipsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extensions = ref.watch(libraryExtensionsProvider);
    if (extensions.isEmpty) return const SizedBox.shrink();
    final filter = ref.watch(libraryFilterProvider);
    final notifier = ref.read(libraryFilterProvider.notifier);
    final accent = ref.watch(accentColorProvider);
    return SizedBox(
      height: 37,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _FormatChip(
              label: '全部类型',
              selected: filter.extension.isEmpty,
              accent: accent,
              onTap: () => notifier.setExtension(''),
            ),
          ),
          for (final ext in extensions)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _FormatChip(
                label: ext.toUpperCase(),
                selected: filter.extension == ext,
                accent: accent,
                onTap: () => notifier.setExtension(filter.extension == ext ? '' : ext),
              ),
            ),
        ],
      ),
    );
  }
}

/// 极紧凑的文件类型筛选胶囊（比 Material Chip 更小，更适合曲库顶部）。
class _FormatChip extends StatelessWidget {
  const _FormatChip({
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
    final bg = selected
        ? accent.withValues(alpha: 0.22)
        : context.appColors.surfaceHigh.withValues(alpha: 0.7);
    final fg = selected ? accent : context.appColors.textSecondary;
    return Center(
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected
                      ? accent.withValues(alpha: 0.55)
                      : context.appColors.divider,
                  width: 0.8,
                ),
              ),
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: fg,
                  fontSize: 13.5,
                  height: 1.1,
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

/// 搜索历史：最近搜索词点击即可再次搜索。
class _SearchHistoryRow extends ConsumerWidget {
  const _SearchHistoryRow({required this.onApply});

  final ValueChanged<String> onApply;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(searchHistoryProvider);
    if (history.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 30,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          Padding(
            padding: EdgeInsets.only(right: 6),
            child: Center(
              child: Text('最近搜索', style: TextStyle(color: context.appColors.textMuted, fontSize: 11)),
            ),
          ),
          for (final term in history)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ActionChip(
                label: Text(term, style: const TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onPressed: () => onApply(term),
              ),
            ),
        ],
      ),
    );
  }
}

/// 歌曲列表：分页懒加载 + 长按多选（区间选择）+ 行尾 `时长 + ⋮`。
class _SongsList extends ConsumerWidget {
  const _SongsList({
    required this.scrollController,
    required this.tracks,
    required this.hasFilter,
    required this.onClearFilter,
  });

  final ScrollController scrollController;
  final List<Track> tracks;
  final bool hasFilter;
  final VoidCallback onClearFilter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tracks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off, size: 40, color: context.appColors.textMuted),
            const SizedBox(height: 8),
            Text('没有匹配的曲目', style: TextStyle(color: context.appColors.textSecondary, fontSize: 14)),
            const SizedBox(height: 6),
            if (hasFilter)
              TextButton(
                onPressed: onClearFilter,
                child: const Text('清除筛选'),
              ),
          ],
        ),
      );
    }
    // 本地已有筛选/排序条件时展示全部结果（分页只用于未筛选的大曲库）。
    final page = ref.watch(libraryPagingProvider);
    final visible = hasFilter ? tracks : page.tracks;
    final more = !hasFilter && page.hasMore;
    return TrackListView(
      controller: scrollController,
      tracks: visible,
      queue: tracks,
      queueIndexFor: (i) {
        final t = visible[i];
        final idx = tracks.indexWhere((x) => x.id == t.id);
        return idx < 0 ? i : idx;
      },
      padding: const EdgeInsets.only(bottom: _kDockReserve),
      footer: more
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
    );
  }
}

bool _albumMatches(AlbumGroup g, String q) {
  if (q.isEmpty) return true;
  return g.name.toLowerCase().contains(q) ||
      g.artist.toLowerCase().contains(q) ||
      g.albumArtist.toLowerCase().contains(q) ||
      g.genre.toLowerCase().contains(q) ||
      (g.year > 0 && g.year.toString().contains(q));
}

String _albumFormatToken(AlbumGroup g) {
  final q = g.quality.trim();
  if (q.isEmpty) return '';
  final i = q.indexOf(' · ');
  return (i > 0 ? q.substring(0, i) : q).toUpperCase();
}

List<AlbumGroup> _sortAlbums(List<AlbumGroup> albums, LibrarySortMode sort) {
  final out = [...albums];
  int byName(AlbumGroup a, AlbumGroup b) => a.name.compareTo(b.name);
  switch (sort) {
    case LibrarySortMode.defaultOrder:
    case LibrarySortMode.title:
    case LibrarySortMode.album:
      out.sort(byName);
    case LibrarySortMode.artist:
      out.sort((a, b) {
        final c = a.artist.compareTo(b.artist);
        return c != 0 ? c : byName(a, b);
      });
    case LibrarySortMode.year:
      out.sort((a, b) {
        if (a.year > 0 && b.year == 0) return -1;
        if (a.year == 0 && b.year > 0) return 1;
        final c = b.year.compareTo(a.year); // 新年份在前
        return c != 0 ? c : byName(a, b);
      });
    case LibrarySortMode.format:
      out.sort((a, b) {
        final c = _albumFormatToken(a).compareTo(_albumFormatToken(b));
        return c != 0 ? c : byName(a, b);
      });
  }
  return out;
}

/// 专辑网格（双列大封面）：封面 + 专辑名 + 歌手/曲目数/年份，点击进入专辑详情页。
class _AlbumsGrid extends ConsumerWidget {
  const _AlbumsGrid({
    required this.query,
    required this.scrollController,
    this.onRowExtent,
  });

  final String query;
  final ScrollController scrollController;
  final ValueChanged<double>? onRowExtent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = query.trim().toLowerCase();
    final all = ref.watch(albumGroupsProvider);
    final sort = ref.watch(librarySortProvider);
    final filtered = q.isEmpty ? all : [for (final g in all) if (_albumMatches(g, q)) g];
    final albums = _sortAlbums(filtered, sort);
    if (albums.isEmpty) {
      return Center(
        child: Text('没有匹配的专辑', style: TextStyle(color: context.appColors.textSecondary)),
      );
    }
    final current = ref.watch(playerProvider.select((s) => s.current));
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final accent = ref.watch(accentColorProvider);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentW = (constraints.maxWidth - 20).clamp(0.0, double.infinity);
            final cellW = ((contentW - 10) / 2).clamp(1.0, double.infinity);
            onRowExtent?.call(cellW / 0.8 + 12);
            return GridView.builder(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(10, 4, 10, _kDockReserve),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 10,
                childAspectRatio: 0.8,
              ),
              itemCount: albums.length,
              itemBuilder: (context, i) {
                final a = albums[i];
                final isCurrent = current != null &&
                    a.tracks.any((t) => isSameTrack(t, current));
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AlbumDetailPage(albumId: a.id, title: a.name),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, c) => Stack(
                            children: [
                              AlbumCover(
                                album: a.name,
                                artworkKey: a.artworkKey,
                                size: c.maxWidth,
                                radius: 8,
                              ),
                              if (isCurrent)
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.55),
                                      shape: BoxShape.circle,
                                    ),
                                    child: PlayingBarsIndicator(
                                      animating: playing,
                                      color: accent,
                                      width: 15,
                                      height: 13,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isCurrent ? accent : context.appColors.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${a.artist} · ${a.trackCount} 首${a.year > 0 ? ' · ${a.year}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: context.appColors.textSecondary, fontSize: 11),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// 歌手列表：圆形头像 + 歌手名 + 曲目数/专辑数，点击进入歌手详情页。
class _ArtistsList extends ConsumerWidget {
  const _ArtistsList({required this.query, required this.scrollController});

  final String query;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = query.trim().toLowerCase();
    final all = ref.watch(artistGroupsProvider);
    final artists = q.isEmpty ? all : [for (final g in all) if (g.name.toLowerCase().contains(q)) g];
    if (artists.isEmpty) {
      return Center(
        child: Text('没有匹配的歌手', style: TextStyle(color: context.appColors.textSecondary)),
      );
    }
    final current = ref.watch(playerProvider.select((s) => s.current));
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final accent = ref.watch(accentColorProvider);
    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.only(top: 2, bottom: _kDockReserve),
      itemCount: artists.length,
      itemExtent: 54,
      itemBuilder: (context, i) {
        final a = artists[i];
        final isCurrent = current != null &&
            a.tracks.any((t) => isSameTrack(t, current));
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          leading: ClipOval(
            child: AlbumCover(album: a.name, artworkKey: a.artworkKey, size: 40, radius: 20),
          ),
          title: Text(
            a.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isCurrent ? accent : context.appColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          subtitle: Text(
            '${a.trackCount} 首曲目 · ${a.albumCount} 张专辑',
            style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5),
          ),
          trailing: isCurrent
              ? Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: PlayingBarsIndicator(
                    animating: playing,
                    color: accent,
                    width: 20,
                    height: 18,
                  ),
                )
              : Icon(Icons.chevron_right_rounded, color: context.appColors.textMuted, size: 20),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => ArtistDetailPage(name: a.name)),
          ),
        );
      },
    );
  }
}

/// 曲库空态：说明如何添加歌曲 + 大按钮入口。
class _EmptyLibraryView extends StatelessWidget {
  const _EmptyLibraryView({
    required this.busy,
    required this.onAddFolder,
    required this.onAddFiles,
    required this.onScan,
  });

  final bool busy;
  final VoidCallback onAddFolder;
  final VoidCallback onAddFiles;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: _kDockReserve),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const BrandLogo(size: 68),
                const SizedBox(height: 2),
                Text(
                  kAppName,
                  style: TextStyle(
                    color: context.appColors.textPrimary,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 8),
                Text('曲库为空',
                    style: TextStyle(color: context.appColors.textSecondary, fontSize: 15.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '选择手机里的任意文件夹（如 QQ / 微信下载目录、浏览器下载目录），或直接扫描手机里的音乐。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.appColors.textMuted, fontSize: 12, height: 1.45),
                  ),
                ),
                const SizedBox(height: 12),
                Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: FilledButton.icon(
                        onPressed: busy ? null : onAddFolder,
                        icon: const Icon(Icons.create_new_folder_outlined, size: 19),
                        label: const Text('添加歌曲 / 扫描本地音乐', style: TextStyle(fontSize: 14.5)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 40,
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : onScan,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('扫描本地音乐'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 40,
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : onAddFiles,
                        icon: const Icon(Icons.audio_file_outlined, size: 18),
                        label: const Text('添加文件'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '支持 mp3 / flac / m4a / aac / ogg / opus / wav / wma / ape。'
                  '也可以从文件管理器把歌曲复制到 Music 目录后点「扫描本地音乐」。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5, height: 1.45),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 我的歌单 Tab
// ---------------------------------------------------------------------------

class _PlaylistsTab extends ConsumerWidget {
  const _PlaylistsTab({required this.sort, required this.onCreate});

  final _PlaylistSort sort;
  final VoidCallback onCreate;

  List<PlaylistSummary> _sorted(List<PlaylistSummary> all) {
    final list = [...all];
    switch (sort) {
      case _PlaylistSort.recent:
        break;
      case _PlaylistSort.name:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case _PlaylistSort.count:
        list.sort((a, b) => b.trackCount.compareTo(a.trackCount));
    }
    return list;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(playlistsProvider);
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Text('读取我的歌单失败：$e', style: TextStyle(color: context.appColors.textSecondary)),
      ),
      data: (raw) {
        final playlists = _sorted(raw);
        if (playlists.isEmpty) {
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: _kDockReserve),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const BrandLogo(size: 68),
                    const SizedBox(height: 10),
                    Text('还没有我的歌单',
                        style: TextStyle(color: context.appColors.textSecondary, fontSize: 15)),
                    const SizedBox(height: 4),
                    Text(
                      '把喜欢的歌曲整理成我的歌单，随时播放',
                      style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: onCreate,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('新建我的歌单'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, _kDockReserve),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 8,
                childAspectRatio: 0.8,
              ),
              itemCount: playlists.length,
              itemBuilder: (context, i) => _PlaylistCard(playlist: playlists[i]),
            ),
          ),
        );
      },
    );
  }
}

class _PlaylistCard extends ConsumerWidget {
  const _PlaylistCard({required this.playlist});

  final PlaylistSummary playlist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = playlist;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlaylistDetailPage(playlistId: p.id, title: p.name),
          ),
        ),
        onLongPress: () => _showPlaylistActionsSheet(context, ref, p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  final size = c.maxWidth < c.maxHeight ? c.maxWidth : c.maxHeight;
                  return Center(
                    child: _PlaylistCollage(keys: p.artworkKeys, size: size),
                  );
                },
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.appColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                SizedBox(width: 2),
                PopupMenuButton<String>(
                  tooltip: '更多操作',
                  color: context.appColors.surfaceHigh,
                  padding: EdgeInsets.zero,
                  onSelected: (action) => _handlePlaylistAction(context, ref, p, action),
                  itemBuilder: (_) => [
                    PopupMenuItem<String>(
                      value: 'play',
                      child: Text('播放全部', style: TextStyle(color: context.appColors.textPrimary)),
                    ),
                    PopupMenuItem<String>(
                      value: 'rename',
                      child: Text('重命名', style: TextStyle(color: context.appColors.textPrimary)),
                    ),
                    PopupMenuItem<String>(
                      value: 'delete',
                      child: Text('删除', style: TextStyle(color: kDangerColor)),
                    ),
                  ],
                  child: SizedBox(
                    width: 26,
                    height: 26,
                    child: Icon(
                      Icons.more_vert_rounded,
                      color: context.appColors.textSecondary,
                      size: 18,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 1),
            Text(
              '${p.trackCount} 首 · ${TrackTile.formatDuration(p.durationMs)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.appColors.textSecondary, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistCollage extends StatelessWidget {
  const _PlaylistCollage({required this.keys, required this.size});

  final List<String> keys;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (keys.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: size,
          height: size,
          color: context.appColors.surfaceHigh,
          alignment: Alignment.center,
          child: BrandMark(size: size * 0.68),
        ),
      );
    }
    final cells = <Widget>[
      for (var i = 0; i < 4; i++)
        Expanded(
          child: i < keys.length
              ? _CollageCell(artworkKey: keys[i], title: '')
              : Container(color: context.appColors.surfaceHigh),
        ),
    ];
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: size,
        height: size,
        child: Column(
          children: [
            Expanded(
              child: Row(children: [
                cells[0],
                const SizedBox(width: 1),
                cells[1],
              ]),
            ),
            const SizedBox(height: 1),
            Expanded(
              child: Row(children: [
                cells[2],
                const SizedBox(width: 1),
                cells[3],
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollageCell extends StatelessWidget {
  const _CollageCell({required this.artworkKey, required this.title});

  final String artworkKey;
  final String title;

  @override
  Widget build(BuildContext context) {
    final image = resolveTrackArtwork(artworkKey);
    if (image == null) {
      return Container(
        color: context.appColors.surfaceHigh,
        alignment: Alignment.center,
        child: Icon(Icons.album_outlined, size: 14, color: context.appColors.textMuted),
      );
    }
    return Image(
      image: ResizeImage.resizeIfNeeded(140, 140, image),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => Container(
        color: context.appColors.surfaceHigh,
        alignment: Alignment.center,
        child: Icon(Icons.album_outlined, size: 14, color: context.appColors.textMuted),
      ),
    );
  }
}

Future<void> _handlePlaylistAction(
  BuildContext context,
  WidgetRef ref,
  PlaylistSummary p,
  String action,
) async {
  switch (action) {
    case 'play':
      final tracks = await ref.read(libraryRepositoryProvider).playlistTracks(p.id);
      if (!context.mounted) return;
      if (tracks.isEmpty) {
        showAppSnack(context, '我的歌单为空，先添加一些歌曲吧');
        return;
      }
      await ref.read(playerProvider.notifier).playQueue(tracks, 0);
      if (context.mounted) openNowPlaying(context);
    case 'rename':
      final name = await promptPlaylistName(
        context,
        title: '重命名我的歌单',
        confirm: '保存',
        initial: p.name,
      );
      if (name == null || name.trim().isEmpty) return;
      await ref.read(playlistsProvider.notifier).rename(p.id, name.trim());
    case 'delete':
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: context.appColors.surface,
          title: Text('删除我的歌单', style: TextStyle(color: context.appColors.textPrimary)),
          content: Text(
            '确定删除“${p.name}”？曲库中的曲目不会被删除。',
            style: TextStyle(color: context.appColors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('删除', style: TextStyle(color: kDangerColor)),
            ),
          ],
        ),
      );
      if (ok == true) {
        await ref.read(playlistsProvider.notifier).delete(p.id);
      }
  }
}

Future<void> _showPlaylistActionsSheet(
  BuildContext context,
  WidgetRef ref,
  PlaylistSummary p,
) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: context.appColors.surface,
    shape: sheetShape(),
    builder: (sheetContext) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetHeader(title: p.name),
          const Divider(height: 1),
          ListTile(
            leading: Icon(Icons.play_arrow_rounded, color: context.appColors.textSecondary),
            title: Text('播放全部', style: TextStyle(color: context.appColors.textPrimary)),
            onTap: () => Navigator.of(sheetContext).pop('play'),
          ),
          ListTile(
            leading: Icon(Icons.edit_outlined, color: context.appColors.textSecondary),
            title: Text('重命名', style: TextStyle(color: context.appColors.textPrimary)),
            onTap: () => Navigator.of(sheetContext).pop('rename'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline, color: kDangerColor),
            title: const Text('删除', style: TextStyle(color: kDangerColor)),
            onTap: () => Navigator.of(sheetContext).pop('delete'),
          ),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  await _handlePlaylistAction(context, ref, p, action);
}

// ---------------------------------------------------------------------------
// 播放列表 Tab（当前播放队列）
// ---------------------------------------------------------------------------

class _PlayQueueTab extends ConsumerWidget {
  const _PlayQueueTab({required this.scrollController});

  final ScrollController scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playerProvider.select((s) => s.queue));
    if (queue.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandLogo(size: 68),
            const SizedBox(height: 10),
            Text(
              '播放列表为空',
              style: TextStyle(color: context.appColors.textSecondary, fontSize: 15),
            ),
            const SizedBox(height: 4),
            Text(
              '播放任意歌曲后会出现在这里',
              style: TextStyle(color: context.appColors.textMuted, fontSize: 12),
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
                '${queue.length} 首曲目',
                style: TextStyle(color: context.appColors.textSecondary, fontSize: 11.5),
              ),
              const Spacer(),
              Text(
                '长按拖动排序',
                style: TextStyle(color: context.appColors.textMuted, fontSize: 10.5),
              ),
            ],
          ),
        ),
        Expanded(
          child: PlayQueueList(
            controller: scrollController,
            padding: const EdgeInsets.only(bottom: _kDockReserve),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 最近播放 Tab
// ---------------------------------------------------------------------------

class _RecentTab extends ConsumerWidget {
  const _RecentTab({required this.scrollController});

  final ScrollController scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(recentPlaysProvider);
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Text('读取最近播放失败：$e', style: TextStyle(color: context.appColors.textSecondary)),
      ),
      data: (tracks) {
        if (tracks.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                BrandLogo(size: 68),
                SizedBox(height: 10),
                Text('还没有播放记录',
                    style: TextStyle(color: context.appColors.textSecondary, fontSize: 15)),
              ],
            ),
          );
        }
        return TrackListView(
          controller: scrollController,
          tracks: tracks,
          padding: const EdgeInsets.only(bottom: _kDockReserve),
        );
      },
    );
  }
}

/// 最近播放顶部栏定位按钮：当前播放曲目在最近播放列表中时可用。
class _RecentLocateButton extends ConsumerWidget {
  const _RecentLocateButton({required this.onLocate});

  final VoidCallback onLocate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(playerProvider.select((s) => s.current));
    final recent = ref.watch(recentPlaysProvider.select((s) => s.value));
    final accent = ref.watch(accentColorProvider);
    final canLocate =
        recent != null && recent.any((t) => isSameTrack(t, current));
    return IconButton(
      tooltip: '定位到正在播放',
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      onPressed: canLocate ? onLocate : null,
      icon: Icon(
        Icons.my_location_rounded,
        size: 19,
        color: canLocate ? accent : context.appColors.textMuted,
      ),
    );
  }
}

/// 最近播放顶部栏清空按钮：与播放列表清空按钮同一套图标样式与尺寸。
class _RecentClearButton extends ConsumerWidget {
  const _RecentClearButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasTracks = ref.watch(
      recentPlaysProvider.select((s) => s.value?.isNotEmpty ?? false),
    );
    return TopBarClearButton(
      tooltip: '清空最近播放',
      enabled: hasTracks,
      onPressed: () {
        ref.read(selectionProvider.notifier).clear();
        ref.read(recentPlaysProvider.notifier).clear();
      },
    );
  }
}
