import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 正在播放标记：三条竖线交错上下跳动的动画（替代行尾的「⋮」更多按钮）。
///
/// 仅在 [animating] 为 true（真正处于播放中）时驱动动画；暂停/恢复会话时
/// 仍显示静态三条，让用户知道这是当前曲目但不持续占用帧调度。
///
/// 用定时器步进相位而不是无限 `AnimationController.repeat`：
/// 1. 每次重绘只在步进时调度，不影响 `pumpAndSettle` 等等待界面稳定的逻辑；
/// 2. 组件销毁时自动取消，避免后台空转。
class PlayingBarsIndicator extends StatefulWidget {
  const PlayingBarsIndicator({
    super.key,
    this.animating = true,
    this.color,
    this.width = 22,
    this.height = 20,
    this.barCount = 3,
  });

  final bool animating;
  final Color? color;
  final double width;
  final double height;
  final int barCount;

  @override
  State<PlayingBarsIndicator> createState() => _PlayingBarsIndicatorState();
}

class _PlayingBarsIndicatorState extends State<PlayingBarsIndicator> {
  static const Duration _step = Duration(milliseconds: 40);
  static const double _cycleSeconds = 0.9;

  Timer? _timer;
  double _phase = 0.15;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant PlayingBarsIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animating != widget.animating) _sync();
  }

  void _sync() {
    _timer?.cancel();
    _timer = null;
    if (widget.animating) {
      _timer = Timer.periodic(_step, (_) {
        if (!mounted) return;
        setState(() {
          _phase = (_phase + _step.inMilliseconds / 1000 / _cycleSeconds) % 1.0;
        });
      });
    } else {
      _phase = 0.15;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.appColors.textSecondary;
    // 用 Semantics 提供可识别标记（同时不依赖 SVG 资源）。
    return Semantics(
      label: '正在播放',
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: CustomPaint(
          painter: _BarsPainter(
            phase: _phase,
            color: color,
            barCount: widget.barCount,
          ),
        ),
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.phase,
    required this.color,
    required this.barCount,
  });

  final double phase;
  final Color color;
  final int barCount;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(2.2, size.width / (barCount * 2.6));
    final gap = size.width / barCount;
    for (var i = 0; i < barCount; i++) {
      // 每条线相位错开，高度在 28%~100% 之间往返，形成跳动的均衡器效果。
      final wave = 0.5 + 0.5 * math.sin((phase * 2 * math.pi) + i * 1.9);
      final factor = 0.28 + 0.72 * wave;
      // 沉底样式：底端对齐同一基线，仅顶端随节奏上下跳动。
      final pad = paint.strokeWidth / 2;
      final maxHeight = math.max(0.0, size.height - pad * 2);
      final h = maxHeight * factor;
      final x = gap * (i + 0.5);
      final bottom = size.height - pad;
      final top = bottom - h;
      canvas.drawLine(Offset(x, top), Offset(x, bottom), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BarsPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.color != color ||
      oldDelegate.barCount != barCount;
}
