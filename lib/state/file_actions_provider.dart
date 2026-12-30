import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/files/file_actions.dart';

/// 原生文件动作（删除 / 分享）；测试里用 `overrideWithValue` 注入假实现。
final fileActionsProvider = Provider<FileActions>((ref) => NativeFileActions());

/// 启动时曲库文件存在性校验；测试里可 `overrideWithValue` 注入假实现。
final trackFileCheckerProvider = Provider<TrackFileChecker>(
  (ref) => NativeTrackFileChecker(),
);
