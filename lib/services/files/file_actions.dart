import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../../domain/models/track.dart';

/// 单个文件删除结果。
enum DeleteStatus {
  /// 手机上的音频文件已真正删除。
  deleted,

  /// 没有删除权限（如 SAF 只读授权、Android 11+ 分区存储限制）。
  permissionDenied,

  /// 其它失败（文件不存在、提供方异常等）。
  failed,
}

class DeleteOutcome {
  const DeleteOutcome(this.status, [this.message]);

  final DeleteStatus status;
  final String? message;

  bool get deleted => status == DeleteStatus.deleted;
}

/// 分享结果：直接分享音频文件 / 回退为分享歌曲信息文本 / 失败。
enum ShareMode { files, text, failed }

class ShareOutcome {
  const ShareOutcome(this.mode, [this.message]);

  final ShareMode mode;
  final String? message;
}

/// 原生文件动作（删除 / 分享）。测试里可 override 为假实现。
abstract class FileActions {
  /// 删除手机上对应的音频文件（本地路径 / SAF 文档 / MediaStore 条目）。
  Future<DeleteOutcome> deleteTrack(Track track);

  /// 调起系统分享面板：能授权文件时直接分享音频，否则回退为 `标题 - 歌手` 文本。
  Future<ShareOutcome> shareTracks(List<Track> tracks);
}

/// 启动时检查曲库内文件是否仍然存在。测试里可 override 为假实现。
abstract class TrackFileChecker {
  /// 返回 [paths] 中在设备上已不存在的路径集合。
  Future<Set<String>> missingPaths(Iterable<String> paths);
}

/// 原生实现：通过 `io.github.wadvcode.wplayer/files` 的 `missingPaths` 批量校验（见 MainActivity.kt）。
///
/// 测试环境 / 原生通道不可用 / 权限异常时返回空集合（保守不删曲目）。
class NativeTrackFileChecker implements TrackFileChecker {
  NativeTrackFileChecker({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(NativeFileActions.channelName);

  final MethodChannel _channel;

  static bool _isTestEnv() => Platform.environment.containsKey('FLUTTER_TEST');

  @override
  Future<Set<String>> missingPaths(Iterable<String> paths) async {
    final list = [for (final path in paths) if (path.trim().isNotEmpty) path];
    if (list.isEmpty || _isTestEnv()) return const {};
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'missingPaths',
        {'paths': list},
      );
      if (raw == null) return const {};
      return {
        for (final item in raw)
          if (item is String && item.isNotEmpty) item,
      };
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    } catch (_) {
      return const {};
    }
  }
}

/// 原生实现：MethodChannel `io.github.wadvcode.wplayer/files`（见 MainActivity.kt）。
class NativeFileActions implements FileActions {
  NativeFileActions({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'io.github.wadvcode.wplayer/files';
  static const defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;

  static bool _isTestEnv() => Platform.environment.containsKey('FLUTTER_TEST');

  @override
  Future<DeleteOutcome> deleteTrack(Track track) async {
    // 单测 / 桌面环境没有原生通道：不触碰平台通道，按失败处理（UI 会提供“仅从曲库移除”）。
    if (_isTestEnv()) {
      return const DeleteOutcome(DeleteStatus.failed, '当前环境不支持删除手机文件');
    }
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'deleteFile',
        {'path': track.path},
      );
      final ok = raw?['ok'] == true;
      if (ok) return const DeleteOutcome(DeleteStatus.deleted);
      final code = raw?['error'] as String?;
      final message = raw?['message'] as String?;
      if (code == 'PERMISSION_DENIED') {
        return DeleteOutcome(DeleteStatus.permissionDenied, message ?? '没有删除该文件的权限');
      }
      return DeleteOutcome(DeleteStatus.failed, message ?? '删除失败');
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED') {
        return DeleteOutcome(DeleteStatus.permissionDenied, e.message ?? '没有删除该文件的权限');
      }
      return DeleteOutcome(DeleteStatus.failed, e.message ?? e.code);
    } on MissingPluginException {
      return const DeleteOutcome(DeleteStatus.failed, '当前环境不支持删除手机文件');
    } catch (e) {
      return DeleteOutcome(DeleteStatus.failed, '$e');
    }
  }

  @override
  Future<ShareOutcome> shareTracks(List<Track> tracks) async {
    if (tracks.isEmpty) return const ShareOutcome(ShareMode.failed, '没有可分享的曲目');
    if (_isTestEnv()) {
      return const ShareOutcome(ShareMode.failed, '当前环境不支持系统分享');
    }
    final text = shareFallbackText(tracks);
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'share',
        {
          'paths': [for (final t in tracks) t.path],
          'text': text,
        },
      );
      if (raw?['usedFiles'] == true) return const ShareOutcome(ShareMode.files);
      if (raw?['shared'] == true) return const ShareOutcome(ShareMode.text);
      return ShareOutcome(ShareMode.failed, raw?['message'] as String? ?? '无法调起系统分享');
    } on PlatformException catch (e) {
      return ShareOutcome(ShareMode.failed, e.message ?? e.code);
    } on MissingPluginException {
      return const ShareOutcome(ShareMode.failed, '当前环境不支持系统分享');
    } catch (e) {
      return ShareOutcome(ShareMode.failed, '$e');
    }
  }
}

/// 回退分享文本：单曲 `标题 - 歌手`，多首追加 `等 N 首`。
String shareFallbackText(List<Track> tracks) {
  if (tracks.isEmpty) return '';
  final first = tracks.first;
  final title = first.title.trim().isEmpty ? '未知曲目' : first.title.trim();
  final artist = first.artist.trim();
  final base = artist.isEmpty ? title : '$title - $artist';
  if (tracks.length == 1) return base;
  return '$base 等 ${tracks.length} 首';
}
