import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/library_scanner.dart' show resolveTrackArtwork;

/// 封面主色（用于迷你播放条 / 正在播放页表面的“微着色”）。
///
/// 无封面、解析失败或测试环境下拿不到图片时返回 `null`，调用方保持中性表面。
/// 同一 `artworkKey` 在 provider 生命周期内缓存，不会每帧重新解码。
final artworkTintProvider = FutureProvider.autoDispose.family<Color?, String>((ref, artworkKey) async {
  final key = artworkKey.trim();
  if (key.isEmpty) return null;
  final provider = resolveTrackArtwork(key);
  if (provider == null) return null;

  final completer = Completer<Color?>();
  ImageStream? stream;
  ImageStreamListener? listener;
  try {
    // 缩小到 24x24 再采样：解码快，足够提取主色。
    stream = ResizeImage.resizeIfNeeded(24, 24, provider).resolve(ImageConfiguration.empty);
    listener = ImageStreamListener(
      (info, _) async {
        try {
          final data = await info.image.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (!completer.isCompleted) {
            completer.complete(data == null ? null : _dominantColor(data));
          }
        } catch (_) {
          if (!completer.isCompleted) completer.complete(null);
        }
      },
      onError: (Object _, StackTrace? _) {
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    stream.addListener(listener);
    return await completer.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () => null,
    );
  } catch (_) {
    return null;
  } finally {
    if (stream != null && listener != null) {
      try {
        stream.removeListener(listener);
      } catch (_) {}
    }
  }
});

Color? _dominantColor(ByteData data) {
  final length = data.lengthInBytes;
  if (length < 4) return null;
  final pixels = length ~/ 4;
  // 最多采样 ~256 个像素，避免大封面遍历开销。
  final stride = (pixels / 256).ceil().clamp(1, 100000);
  var r = 0.0, g = 0.0, b = 0.0, weight = 0.0;
  for (var i = 0; i < pixels; i += stride) {
    final o = i * 4;
    final pr = data.getUint8(o);
    final pg = data.getUint8(o + 1);
    final pb = data.getUint8(o + 2);
    final pa = data.getUint8(o + 3);
    if (pa < 32) continue;
    final maxC = pr > pg ? (pr > pb ? pr : pb) : (pg > pb ? pg : pb);
    final minC = pr < pg ? (pr < pb ? pr : pb) : (pg < pb ? pg : pb);
    final lum = (pr + pg + pb) / 3.0;
    // 跳过纯黑/纯白，并按饱和度 + 中间亮度加权，让主色更有代表性。
    if (lum < 20 || lum > 238) continue;
    final sat = (maxC - minC) / 255.0;
    final w = 0.25 + sat * 0.75;
    r += pr * w;
    g += pg * w;
    b += pb * w;
    weight += w;
  }
  if (weight <= 0) {
    // 全是黑/白：取平均灰度色。
    for (var i = 0; i < pixels; i += stride * 4) {
      final o = i * 4;
      r += data.getUint8(o);
      g += data.getUint8(o + 1);
      b += data.getUint8(o + 2);
      weight += 1;
    }
    if (weight <= 0) return null;
  }
  return Color.fromARGB(255, (r / weight).round().clamp(0, 255), (g / weight).round().clamp(0, 255), (b / weight).round().clamp(0, 255));
}
