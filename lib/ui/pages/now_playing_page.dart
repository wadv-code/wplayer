import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/repositories/library_scanner.dart' show resolveTrackArtwork;
import '../../domain/models/lyrics.dart';
import '../../domain/models/track.dart';
import '../../state/library_provider.dart';
import '../../state/lyrics_provider.dart';
import '../../state/player_provider.dart';
import '../../state/settings_provider.dart';
import '../../state/track_actions.dart';
import '../widgets/album_tile.dart';
import '../widgets/brand_logo.dart';
import '../widgets/now_playing_route.dart';
import '../widgets/playing_bars.dart';
import '../widgets/track_info_sheet.dart';
import '../widgets/track_tile.dart';
import 'equalizer_page.dart';

/// 正在播放页（全屏 · 深色紧凑风格）。从迷你播放条或曲目列表进入。
///
///  - 动态背景：随当前曲目 / 强调色变化的渐变光晕（下滑时渐隐，透出下层页面）；
///  - 封面：Hero 与迷你播放条共享，从迷你封面放大；播放时黑胶转盘缓缓旋转；
///  - 进度条：细进度线 + 可拖动跳转；
///  - 控制区：播放模式 + 上一首 / 播放暂停 / 下一首，标题旁快速喜欢；
///  - 歌词：本地同名 `.lrc` 或内嵌歌词，随进度滚动高亮，点歌词行可跳转；
///  - 播放队列：点击切歌、拖拽排序、移除；
///  - 下滑收起：跟随手指下移、背景渐隐，超过约 110dp 或速度足够快即收起，否则回弹。
class NowPlayingPage extends ConsumerStatefulWidget {
  const NowPlayingPage({super.key});

  @override
  ConsumerState<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends ConsumerState<NowPlayingPage> {
  static const double _dismissDistance = 110;
  static const double _dismissVelocity = 750;

  bool _showQueue = false;
  bool _showLyrics = false;
  double _dragDy = 0;
  bool _dragging = false;
  Timer? _restoreOpaqueTimer;

  @override
  void dispose() {
    _restoreOpaqueTimer?.cancel();
    super.dispose();
  }

  NowPlayingRoute? _route() {
    final r = ModalRoute.of(context);
    return r is NowPlayingRoute ? r : null;
  }

  void _onDragStart(DragStartDetails details) {
    _restoreOpaqueTimer?.cancel();
    _route()?.setInteractiveOpaque(false);
    if (!_dragging) setState(() => _dragging = true);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    setState(() {
      _dragDy = (_dragDy + details.delta.dy).clamp(0.0, 640.0);
    });
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    final velocity = details.primaryVelocity ?? 0;
    final dismiss = _dragDy >= _dismissDistance ||
        (velocity > _dismissVelocity && _dragDy > 24);
    if (dismiss) {
      setState(() => _dragging = false);
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _dragDy = 0;
      _dragging = false;
    });
    _restoreOpaqueTimer?.cancel();
    _restoreOpaqueTimer = Timer(const Duration(milliseconds: 230), () {
      if (!mounted || _dragging || _dragDy > 0) return;
      _route()?.setInteractiveOpaque(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(currentTrackProvider);
    if (current == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('正在播放')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BrandLogo(size: 76),
              SizedBox(height: 12),
              Text('没有正在播放的曲目', style: TextStyle(color: context.appColors.textSecondary)),
            ],
          ),
        ),
      );
    }
    final accent = ref.watch(accentColorProvider);
    final accentLight = ref.watch(accentLightColorProvider);
    final accentDim = ref.watch(accentDimColorProvider);
    final hasLyrics = ref.watch(currentLyricsProvider).value?.hasLyrics ?? false;
    final dragProgress = (_dragDy / 360).clamp(0.0, 1.0);
    final bgOpacity = 1 - 0.9 * dragProgress;

    final Widget mainView = _showQueue
        ? _QueueView(current: current)
        : _showLyrics
            ? _LyricsView(track: current)
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: _onDragStart,
                onVerticalDragUpdate: _onDragUpdate,
                onVerticalDragEnd: _onDragEnd,
                child: _PlayerView(
                  track: current,
                  onCollapse: () => Navigator.of(context).maybePop(),
                  onCoverTap: () => setState(() {
                    _showLyrics = true;
                    _showQueue = false;
                  }),
                  onOpenQueue: () => setState(() {
                    _showQueue = true;
                    _showLyrics = false;
                  }),
                ),
              );

    return PopScope(
      // 歌词/队列子视图打开时，系统返回先回到封面主视图，而不是退出播放页。
      canPop: !_showLyrics && !_showQueue,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showLyrics || _showQueue) {
          setState(() {
            _showLyrics = false;
            _showQueue = false;
          });
        }
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: Opacity(
                opacity: bgOpacity,
                child: _NowPlayingBackground(
                  track: current,
                  accent: accent,
                  accentLight: accentLight,
                  accentDim: accentDim,
                ),
              ),
            ),
            AnimatedContainer(
              duration: _dragging ? Duration.zero : const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(0, _dragDy, 0),
              child: SafeArea(
                child: Column(
                  children: [
                    _buildTopBar(
                      context,
                      accent: accent,
                      hasLyrics: hasLyrics,
                    ),
                    Expanded(child: mainView),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 顶栏返回键：歌词/队列子视图打开时先回到封面主视图，否则退出播放页。
  void _onBack() {
    if (_showLyrics || _showQueue) {
      setState(() {
        _showLyrics = false;
        _showQueue = false;
      });
      return;
    }
    Navigator.of(context).maybePop();
  }

  Widget _buildTopBar(BuildContext context, {required Color accent, required bool hasLyrics}) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          // 返回键（歌词/队列子视图先回到封面，否则退出本页；不触发下滑手势）。
          BackButton(color: context.appColors.textPrimary, onPressed: _onBack),
          // 标题占据剩余空间（左对齐），把右侧功能键推到最右，彼此间距靠 [gap] 拉开。
          Expanded(
            child: Text(
              '正在播放',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.appColors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              ),
            ),
          ),
          ..._buildTopActions(context, accent: accent, hasLyrics: hasLyrics),
        ],
      ),
    );
  }

  /// 右侧三个功能键：歌曲信息 / 歌词 / 均衡器（播放队列键已移到下方右侧）。
  List<Widget> _buildTopActions(
    BuildContext context, {
    required Color accent,
    required bool hasLyrics,
  }) {
    const gap = SizedBox(width: 6);
    final actions = <Widget>[
      _TopIcon(
        tooltip: '歌曲信息',
        icon: Icons.info_outline_rounded,
        onPressed: () {
          final current = ref.read(currentTrackProvider);
          if (current != null) showTrackInfoSheet(context, current);
        },
      ),
      _TopIcon(
        tooltip: _showLyrics ? '关闭歌词' : '歌词',
        icon: _showLyrics ? Icons.lyrics_rounded : Icons.lyrics_outlined,
        color: _showLyrics || hasLyrics ? accent : null,
        onPressed: () => setState(() {
          _showLyrics = !_showLyrics;
          if (_showLyrics) _showQueue = false;
        }),
      ),
      _TopIcon(
        tooltip: '均衡器',
        icon: Icons.equalizer_rounded,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const EqualizerPage()),
        ),
      ),
    ];
    final out = <Widget>[];
    for (var i = 0; i < actions.length; i++) {
      if (i > 0) out.add(gap);
      out.add(actions[i]);
    }
    out.add(const SizedBox(width: 6));
    return out;
  }
}

class _TopIcon extends StatelessWidget {
  const _TopIcon({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.color,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      icon: Icon(icon, size: 21, color: color ?? context.appColors.textPrimary),
      onPressed: onPressed,
    );
  }
}

/// 正在播放页背景（深色紧凑风格）：有封面时用专辑封面高斯模糊铺满并压暗，
/// 无封面时回退到随强调色变化的渐变光晕。
///
/// 用 `ImageFilter.blur` + 一层半透明黑色遮罩，保证前景文字始终清晰；整块
/// `RepaintBoundary` 隔离，避免播放进度高频刷新时重复重绘背景。
class _NowPlayingBackground extends StatelessWidget {
  const _NowPlayingBackground({
    required this.track,
    required this.accent,
    required this.accentLight,
    required this.accentDim,
  });

  final Track track;
  final Color accent;
  final Color accentLight;
  final Color accentDim;

  @override
  Widget build(BuildContext context) {
    final image = track.hasArtwork ? resolveTrackArtwork(track.artworkKey) : null;
    if (image == null) {
      return _GradientBackground(
        accent: accent,
        accentLight: accentLight,
        accentDim: accentDim,
      );
    }
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 放大裁切后模糊，避免边缘出现暗角。
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
            child: Transform.scale(
              scale: 1.35,
              child: Image(
                image: ResizeImage.resizeIfNeeded(360, 360, image),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _GradientBackground(
                  accent: accent,
                  accentLight: accentLight,
                  accentDim: accentDim,
                ),
              ),
            ),
          ),
          // 压暗层：上深下更深，保证文字/控件可读。
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.55),
                  Colors.black.withValues(alpha: 0.78),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 渐变光晕背景（无封面时的回退）：随强调色变化的多层径向柔光。
class _GradientBackground extends StatelessWidget {
  const _GradientBackground({
    required this.accent,
    required this.accentLight,
    required this.accentDim,
  });

  final Color accent;
  final Color accentLight;
  final Color accentDim;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.appColors.background,
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            accentDim.withValues(alpha: 0.55),
            context.appColors.background,
            accent.withValues(alpha: 0.16),
          ],
          stops: const [0.0, 0.55, 1.0],
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(-0.65, 0.75),
            radius: 0.9,
            colors: [
              accentLight.withValues(alpha: 0.22),
              accentLight.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    );
  }
}

/// 正在播放主视图（大封面默认风格）：
/// 居中大方形圆角封面 → 标题+喜欢 → 歌手 → 进度条 → 五键控制排
/// （左模式切换 · 上一首 · 播放/暂停 · 下一首 · 右播放队列）。
class _PlayerView extends ConsumerWidget {
  const _PlayerView({
    required this.track,
    required this.onCollapse,
    required this.onCoverTap,
    required this.onOpenQueue,
  });

  final Track track;
  final VoidCallback onCollapse;

  /// 点击封面进入歌词界面。
  final VoidCallback onCoverTap;

  /// 打开播放队列视图。
  final VoidCallback onOpenQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 只订阅播放状态；进度/时长等高频字段由 [_ProgressBar] 自己 select 订阅。
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final sleepRemaining = ref.watch(playerProvider.select((s) => s.sleepRemaining));
    final player = ref.read(playerProvider.notifier);
    final accent = ref.watch(accentColorProvider);
    final all = ref.watch(libraryProvider).value;
    final fresh = all == null
        ? track
        : all.firstWhere((t) => t.id == track.id, orElse: () => track);

    return Column(
      children: [
        // 顶部收起按钮（不触发下滑手势也能收起）。
        SizedBox(
          height: 24,
          child: IconButton(
            tooltip: '收起',
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 22,
              color: context.appColors.textMuted,
            ),
            onPressed: onCollapse,
          ),
        ),
        // 居中大方形圆角封面（深色紧凑风格），Hero 与迷你条共享。
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 4),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: _CoverTapArea(
                  onTap: onCoverTap,
                  child: Hero(
                    tag: kNowPlayingCoverHeroTag,
                    child: _AlbumArtCover(
                      key: ValueKey(track.id),
                      track: track,
                      accent: accent,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // 标题 + 喜欢红心。
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: context.appColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: fresh.liked ? '取消喜欢' : '喜欢',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                icon: Icon(
                  fresh.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  size: 19,
                  color: fresh.liked ? const Color(0xFFEF5350) : context.appColors.textSecondary,
                ),
                onPressed: () => ref.read(trackActionsProvider).toggleLiked(ref, [fresh]),
              ),
            ],
          ),
        ),
        const SizedBox(height: 1),
        // 歌手 + 睡眠定时。
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.appColors.textSecondary, fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            _SleepTimerChip(remainingMs: sleepRemaining, onTap: () => _showSleepTimerSheet(context, ref)),
          ],
        ),
        const SizedBox(height: 6),
        // 进度条：自行 select 订阅 position/duration，避免整页随进度每 ~200ms 重建。
        _ProgressBar(onSeek: player.seek),
        // 五键控制排：播放模式（单键循环切换） · 上一首 · 播放暂停 · 下一首 · 播放队列。
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const PlayModeButton(),
              IconButton(
                tooltip: '上一首',
                icon: const Icon(Icons.skip_previous_rounded, size: 36),
                onPressed: player.previous,
              ),
              IconButton(
                tooltip: playing ? '暂停' : '播放',
                iconSize: 64,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 72, height: 72),
                icon: Icon(
                  playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                  color: accent,
                ),
                onPressed: player.toggle,
              ),
              IconButton(
                tooltip: '下一首',
                icon: const Icon(Icons.skip_next_rounded, size: 36),
                onPressed: player.next,
              ),
              IconButton(
                tooltip: '播放队列',
                icon: Icon(
                  Icons.queue_music_rounded,
                  size: 24,
                  color: context.appColors.textSecondary,
                ),
                onPressed: onOpenQueue,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

/// 封面点击区：用原始 [Listener] 判定轻点，不注册手势识别器。
///
/// 若用 `GestureDetector(onTap:)`，它会与页面的下滑收起手势在同一个手势竞技场里
/// 竞争，导致下滑时首段位移被 slop 吞掉、响应变迟钝。用 Listener 只监听事件、
/// 不参与竞技场，下滑手势保持原有灵敏度，轻点则触发 [onTap]（进入歌词）。
class _CoverTapArea extends StatefulWidget {
  const _CoverTapArea({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  State<_CoverTapArea> createState() => _CoverTapAreaState();
}

class _CoverTapAreaState extends State<_CoverTapArea> {
  int? _pointer;
  Offset? _downPos;

  void _reset() {
    _pointer = null;
    _downPos = null;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        if (_pointer != null) return;
        _pointer = e.pointer;
        _downPos = e.position;
      },
      onPointerUp: (e) {
        if (e.pointer != _pointer) return;
        final down = _downPos;
        _reset();
        if (down != null && (e.position - down).distance <= 12) {
          widget.onTap();
        }
      },
      onPointerCancel: (e) {
        if (e.pointer == _pointer) _reset();
      },
      child: widget.child,
    );
  }
}

/// 正在播放页的大方形圆角封面（大封面默认风格）。
///
/// 与迷你条共用 Hero tag；用 [CoverArtwork] 复用统一封面解析（内嵌/MediaStore/占位）。
class _AlbumArtCover extends StatelessWidget {
  const _AlbumArtCover({
    super.key,
    required this.track,
    required this.accent,
  });

  final Track track;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 28,
              offset: const Offset(0, 12),
              spreadRadius: 0,
            ),
            BoxShadow(
              color: accent.withValues(alpha: 0.16),
              blurRadius: 24,
              spreadRadius: -6,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.maxWidth;
              return CoverArtwork(
                artworkKey: track.artworkKey,
                title: track.title,
                size: size,
                radius: 16,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 睡眠定时器标签：未开启时显示“睡眠定时”；开启后显示剩余 mm:ss（点击可修改/关闭）。
class _SleepTimerChip extends StatelessWidget {
  const _SleepTimerChip({required this.remainingMs, required this.onTap});

  final int remainingMs;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = remainingMs > 0;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: context.appColors.surfaceHigh.withValues(alpha: 0.8),
          border: Border.all(
            color: active ? context.appColors.accent.withValues(alpha: 0.6) : context.appColors.divider,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.bedtime_outlined,
              size: 12,
              color: active ? context.appColors.accent : context.appColors.textSecondary,
            ),
            const SizedBox(width: 3),
            Text(
              active ? '${_fmtRemaining(remainingMs)} 后暂停' : '睡眠定时',
              style: TextStyle(
                fontSize: 10.5,
                color: active ? context.appColors.accent : context.appColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _fmtRemaining(int ms) {
    final totalSeconds = (ms / 1000).ceil();
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

/// 睡眠定时器选项面板：关闭 / 5 / 15 / 30 / 60 分钟。
Future<void> _showSleepTimerSheet(BuildContext context, WidgetRef ref) async {
  const options = [0, 5, 15, 30, 60];
  final selected = await showModalBottomSheet<int>(
    context: context,
    backgroundColor: context.appColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (sheetContext) {
      final current = ref.read(playerProvider).sleepMinimum;
      final accent = ref.read(accentColorProvider);
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                '睡眠定时器',
                style: TextStyle(color: context.appColors.textPrimary, fontWeight: FontWeight.w600, fontSize: 15),
              ),
            ),
            const Divider(height: 1),
            for (final minutes in options)
              ListTile(
                leading: Icon(
                  minutes == 0 ? Icons.timer_off_outlined : Icons.bedtime_outlined,
                  color: current == minutes ? accent : context.appColors.textSecondary,
                ),
                title: Text(
                  minutes == 0 ? '关闭' : '$minutes 分钟后暂停播放',
                  style: TextStyle(
                    color: current == minutes ? accent : context.appColors.textPrimary,
                  ),
                ),
                trailing: current == minutes ? Icon(Icons.check, color: accent) : null,
                onTap: () => Navigator.of(sheetContext).pop(minutes),
              ),
          ],
        ),
      );
    },
  );
  if (selected == null || !context.mounted) return;
  final player = ref.read(playerProvider.notifier);
  if (selected == 0) {
    player.cancelSleepTimer();
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已关闭睡眠定时器')));
  } else {
    player.startSleepTimer(selected);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('将在 $selected 分钟后暂停播放')));
  }
}

class _ProgressBar extends ConsumerWidget {
  const _ProgressBar({required this.onSeek});

  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playerProvider.select((s) => s.position));
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    final totalMs = duration.inMilliseconds <= 0 ? 1 : duration.inMilliseconds;
    final value = position.inMilliseconds.clamp(0, totalMs).toDouble();
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          ),
          child: Slider(
            value: value,
            max: totalMs.toDouble(),
            onChanged: (v) => onSeek(Duration(milliseconds: v.round())),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_fmt(position), style: TextStyle(color: context.appColors.textMuted, fontSize: 11)),
              Text(_fmt(duration), style: TextStyle(color: context.appColors.textMuted, fontSize: 11)),
            ],
          ),
        ),
      ],
    );
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes.toString();
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

/// 歌词面板：加载本地 .lrc / 内嵌歌词，当前行高亮 + 自动滚动居中，点击行跳转进度。
class _LyricsView extends ConsumerStatefulWidget {
  const _LyricsView({required this.track});

  final Track track;

  @override
  ConsumerState<_LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<_LyricsView> {
  final ScrollController _controller = ScrollController();
  int _lastScrolledIndex = -1;
  bool _userScrolled = false;
  Timer? _resumeTimer;

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// 行高固定（约 56），把高亮行滚到视口中间；用户手动滚动后 4 秒内不抢滚动。
  void _scrollToIndex(int index, int total) {
    if (!_controller.hasClients) return;
    const rowExtent = 56.0;
    final viewport = _controller.position.viewportDimension;
    final target = (index * rowExtent - viewport / 2 + rowExtent / 2)
        .clamp(0.0, _controller.position.maxScrollExtent);
    _controller.animateTo(target, duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(currentLyricsProvider);
    if (!ref.watch(currentLyricsProvider).hasValue && async.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final result = async.value ?? LyricsResult.empty;
    if (!result.hasLyrics) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lyrics_outlined, size: 44, color: context.appColors.textMuted),
            SizedBox(height: 8),
            Text('暂无歌词', style: TextStyle(color: context.appColors.textSecondary, fontSize: 14)),
            SizedBox(height: 4),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                '把同名 .lrc 歌词文件放在歌曲同一目录，或使用内嵌歌词的音频文件即可显示。',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5, height: 1.45),
              ),
            ),
          ],
        ),
      );
    }
    final lines = result.lyrics.lines;
    final currentIndex = ref.watch(currentLyricIndexProvider);
    if (currentIndex >= 0 && currentIndex != _lastScrolledIndex && !_userScrolled) {
      _lastScrolledIndex = currentIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToIndex(currentIndex, lines.length);
      });
    }
    final accent = ref.watch(accentColorProvider);
    final player = ref.read(playerProvider.notifier);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.appColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                result.source == LyricsSource.lrcFile ? '本地歌词' : '内嵌歌词',
                style: TextStyle(color: context.appColors.textMuted, fontSize: 10.5),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n is UserScrollNotification) {
                _userScrolled = true;
                _resumeTimer?.cancel();
                _resumeTimer = Timer(const Duration(seconds: 4), () {
                  if (mounted) setState(() => _userScrolled = false);
                });
              }
              return false;
            },
            child: ListView.builder(
              controller: _controller,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              itemExtent: 56,
              itemCount: lines.length,
              itemBuilder: (context, i) {
                final line = lines[i];
                final active = i == currentIndex;
                return InkWell(
                  onTap: () => player.seek(Duration(milliseconds: line.timeMs)),
                  child: Center(
                    child: Text(
                      line.text.isEmpty ? '♪' : line.text,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active ? accent : context.appColors.textSecondary,
                        fontSize: active ? 19.5 : 17.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                        height: 1.3,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Row(
            children: [
              Icon(Icons.touch_app_outlined, size: 13, color: context.appColors.textMuted),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '点击歌词行可跳转到对应进度',
                  style: TextStyle(color: context.appColors.textMuted, fontSize: 10.5),
                ),
              ),
              PlayModeButton(compact: true),
            ],
          ),
        ),
      ],
    );
  }
}

class _QueueView extends ConsumerWidget {
  const _QueueView({required this.current});

  final Track current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const Column(
      children: [
        _QueueHeader(),
        Divider(height: 1),
        Expanded(child: _QueueList()),
      ],
    );
  }
}

/// 队列标题：只订阅队列长度（不订阅 position，避免每 2 秒重建列表）。
class _QueueHeader extends ConsumerWidget {
  const _QueueHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final length = ref.watch(playerProvider.select((s) => s.queueLength));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        children: [
          Icon(Icons.queue_music, color: context.appColors.textSecondary, size: 20),
          const SizedBox(width: 6),
          Text(
            '播放队列（$length）',
            style: TextStyle(color: context.appColors.textPrimary, fontSize: 14.5),
          ),
          const Spacer(),
          Text(
            '长按拖动排序',
            style: TextStyle(color: context.appColors.textMuted, fontSize: 10.5),
          ),
        ],
      ),
    );
  }
}

/// 队列列表：只订阅队列本身与当前索引，避免进度事件触发列表重建。
class _QueueList extends ConsumerWidget {
  const _QueueList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playerProvider.select((s) => s.queue));
    final index = ref.watch(playerProvider.select((s) => s.index));
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final player = ref.read(playerProvider.notifier);
    final accent = ref.watch(accentColorProvider);
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      itemCount: queue.length,
      padding: const EdgeInsets.only(bottom: 16),
      onReorder: (oldIndex, newIndex) => player.reorder(oldIndex, newIndex),
      itemBuilder: (context, i) {
        final track = queue[i];
        final isCurrent = i == index;
        return Material(
          key: ValueKey('${track.id}_${track.path}_$i'),
          color: Colors.transparent,
          child: SizedBox(
            height: kTrackRowHeight,
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: i,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(Icons.drag_handle, color: context.appColors.textMuted, size: 18),
                  ),
                ),
                Expanded(
                  child: TrackTile(
                    track: track,
                    onTap: () => playOrOpenNowPlaying(
                      context,
                      ref,
                      queue,
                      i,
                      openPage: false,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isCurrent)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: PlayingBarsIndicator(
                              animating: playing,
                              color: accent,
                              width: 18,
                              height: 16,
                            ),
                          ),
                        IconButton(
                          tooltip: '移出队列',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                          icon: Icon(Icons.close, color: context.appColors.textSecondary, size: 16),
                          onPressed: queue.length <= 1 ? null : () => player.removeFromQueue(i),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
