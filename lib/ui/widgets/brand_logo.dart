import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme/app_theme.dart';

/// wPlayer 应用名与版本号（与 pubspec.yaml 的 `version: 1.0.0+1` 保持一致）。
const String kAppName = 'wPlayer';
const String kAppVersion = '1.0.3';

/// 品牌素材（vector 源 + PNG 位图，均由 `tool/render_brand_icons.py` 同源生成）。
///
/// - `assets/branding/wplayer_logo.svg`：亮青蓝渐变圆角方形底 + 墨蓝黑胶唱片 + 亮色唱片标 + 墨蓝音符（1024 画布，矢量源）。
/// - `assets/branding/wplayer_logo.png`：完整 logo 位图 1024x1024（关于弹窗 / 空态等大尺寸展示）。
/// - `assets/branding/wplayer_mark.png`：透明底仅图形 mark 512x512（迷你播放条占位等小尺寸展示）。
///
/// 注意：应用内背景是深色（#0E1116 / #161B22），[BrandLogo] 在 [BrandMark] 外再包一层圆角亮色渐变底，
/// 让透明底墨蓝 mark 在深色界面里同样清晰可见；[BrandLogo] 真机直接用带亮色底的完整 logo 位图。
class BrandAssets {
  BrandAssets._();

  static const logoPng = 'assets/branding/wplayer_logo.png';
  static const markPng = 'assets/branding/wplayer_mark.png';
  static const logoPng2x = 'assets/branding/2.0x/wplayer_logo.png';
  static const logoPng3x = 'assets/branding/3.0x/wplayer_logo.png';
  static const logoPng4x = 'assets/branding/4.0x/wplayer_logo.png';
  static const logoSvg = 'assets/branding/wplayer_logo.svg';
}

/// 测试进程（`flutter test` 会设置 FLUTTER_TEST=true）：加载真实 PNG 字节在 Flutter
/// 测试宿主里容易失败，改用纯矢量 [SvgPicture.asset] 渲染同一份设计源。
final bool kUseBitmapBrandAssets = !Platform.environment.containsKey('FLUTTER_TEST');

/// 品牌完整 logo（圆角方形亮青蓝渐变底 + 墨蓝黑胶唱片 + 音符）：关于弹窗 / 各页空态。
///
/// 真机用 PNG 位图（`wplayer_logo.png`，自带亮色圆角底），测试用 SVG（同一设计源）叠在
/// 同一份亮色渐变圆角底 [BrandBackdrop] 上（SVG 源本身是直角画布，圆角与底色由外层提供，
/// 与 PNG 视觉一致）；外层用 [Semantics] 标注，便于无障碍与测试定位品牌 logo。
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final Widget logo;
    if (kUseBitmapBrandAssets) {
      logo = Image.asset(
        BrandAssets.logoPng,
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'wPlayer logo',
        gaplessPlayback: true,
      );
    } else {
      logo = BrandBackdrop(
        size: size,
        child: SvgPicture.asset(
          BrandAssets.logoSvg,
          width: size,
          height: size,
          fit: BoxFit.contain,
        ),
      );
    }
    return Semantics(label: 'wPlayer logo', image: true, child: logo);
  }
}

/// 品牌 mark（透明底墨蓝黑胶唱片 + 亮色唱片标 + 墨蓝音符）：迷你播放条无封面占位等小尺寸场景。
///
/// 应用内页面是深色底，透明底墨蓝 mark 在深色上对比不足，所以 [BrandMark] 同样垫一层
/// 亮色渐变圆角底 [BrandBackdrop]（与启动页/桌面图标的亮色背景呼应，44px 小尺寸也清晰）。
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    final Widget mark;
    if (kUseBitmapBrandAssets) {
      mark = Image.asset(
        BrandAssets.markPng,
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'wPlayer mark',
        gaplessPlayback: true,
      );
    } else {
      mark = SvgPicture.asset(
        BrandAssets.logoSvg,
        width: size,
        height: size,
        fit: BoxFit.contain,
      );
    }
    return Semantics(
      label: 'wPlayer mark',
      image: true,
      child: BrandBackdrop(size: size, child: mark),
    );
  }
}

/// 品牌亮色渐变圆角底（#1EA8F5 -> #29B6F6 -> #4DD0E1 左上 -> 右下，圆角 22% ≈ SVG 的 r=224/1024）。
///
/// 供 [BrandLogo] / [BrandMark] 在深色界面里托住墨蓝图形；真机 [BrandLogo] 的 PNG 自带同款底，
/// 这里主要给 `flutter test` 下的 SVG 路径和透明底 [BrandMark] 使用。用 [DecoratedBox] 手绘渐变，
/// 无额外依赖、无自绘深色背景色。
class BrandBackdrop extends StatelessWidget {
  const BrandBackdrop({super.key, required this.size, required this.child});

  final double size;
  final Widget child;

  /// 与 `assets/branding/wplayer_logo.svg` 的 `#bg` 渐变一致。
  static const brandGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF1EA8F5), Color(0xFF29B6F6), Color(0xFF4DD0E1)],
    stops: [0.0, 0.48, 1.0],
  );

  /// 与 SVG 圆角 r=224 / 画布 1024 对应。
  static const double cornerRadiusRatio = 224 / 1024;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * cornerRadiusRatio),
        gradient: brandGradient,
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// 品牌「关于」弹窗：logo + 应用名 + 版本号 + 一句话说明。
Future<void> showAboutWPlayerDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AboutWPlayerDialog(
      onClose: () => Navigator.of(dialogContext).pop(),
    ),
  );
}

class AboutWPlayerDialog extends StatelessWidget {
  const AboutWPlayerDialog({super.key, this.onClose});

  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.appColors.surface,
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      title: Text(
        '关于',
        style: TextStyle(color: context.appColors.textPrimary, fontSize: 18, fontWeight: FontWeight.w600),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BrandLogo(size: 96),
          const SizedBox(height: 16),
          Text(
            kAppName,
            style: TextStyle(
              color: context.appColors.textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '版本 $kAppVersion',
            style: TextStyle(color: context.appColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 16),
          Text(
            '本地音乐播放器\n青蓝唱片 · 本地声场',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.appColors.textMuted, fontSize: 12, height: 1.5),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: onClose ?? () => Navigator.of(context).pop(),
          child: Text('关闭', style: TextStyle(color: context.appColors.accent)),
        ),
      ],
    );
  }
}
