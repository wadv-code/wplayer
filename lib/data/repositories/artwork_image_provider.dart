import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import 'scan_types.dart';

/// 通过原生通道读取 `content://` 封面（专辑封面 / 内嵌封面）的 ImageProvider。
///
/// Flutter 的 [NetworkImage] 不支持 `content://`，这里把读取交给 Android 原生
/// `MediaStore` 通道的 `readArtwork` 方法（ContentResolver 流 / 缩略图 /
/// MediaMetadataRetriever 内嵌图），拿到字节后交给引擎解码。
/// 解码结果由 Flutter 的全局 ImageCache 缓存；失败时由 UI 的 errorBuilder 回退占位图。
class ArtworkImageProvider extends ImageProvider<ArtworkImageProvider> {
  const ArtworkImageProvider(this.key);

  /// 封面关键字（`content://...`）。
  final String key;

  static const MethodChannel _channel = MethodChannel(kMediaStoreChannel);

  @override
  Future<ArtworkImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<ArtworkImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(ArtworkImageProvider key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _loadCodec(key, decode),
      scale: 1.0,
      debugLabel: 'ArtworkImageProvider(${key.key})',
    );
  }

  Future<ui.Codec> _loadCodec(ArtworkImageProvider key, ImageDecoderCallback decode) async {
    final raw = await _channel.invokeMethod<Uint8List>('readArtwork', {'uri': key.key});
    if (raw == null || raw.isEmpty) {
      throw StateError('无法读取封面：${key.key}');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(raw);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) => other is ArtworkImageProvider && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => 'ArtworkImageProvider($key)';
}
