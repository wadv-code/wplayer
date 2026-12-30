import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/update_service.dart';

/// 弹出版本更新流程：确认 → 下载（带进度，可取消）→ 拉起系统安装器
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateService service,
  UpdateInfo info, {
  Color? accent,
}) async {
  final effectiveAccent = accent ?? context.appColors.accent;
  final currentVersion = await service.currentVersionLabel();
  if (!context.mounted) return;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: context.appColors.surface,
        title: Row(
          children: [
            _Badge(accent: effectiveAccent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '发现新版本',
                style: TextStyle(fontSize: 16, color: context.appColors.textPrimary),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _VersionFlow(from: currentVersion, to: info.versionName, accent: effectiveAccent),
            const SizedBox(height: 12),
            Text(
              info.notes.isEmpty ? '建议更新到最新版本，获得更好的体验。' : info.notes,
              style: TextStyle(
                color: context.appColors.textSecondary,
                fontSize: 13,
                height: 1.6,
              ),
            ),
            if (info.force) ...[
              const SizedBox(height: 10),
              Text(
                '此版本为重要更新，建议尽快安装。',
                style: TextStyle(color: effectiveAccent, fontSize: 12),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('稍后', style: TextStyle(color: context.appColors.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: effectiveAccent),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('立即更新'),
          ),
        ],
      );
    },
  );

  if (confirmed != true || !context.mounted) return;

  final path = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DownloadDialog(
      service: service,
      info: info,
      from: currentVersion,
      accent: effectiveAccent,
    ),
  );
  if (path == null || !context.mounted) return;

  try {
    await service.install(path);
  } on UpdateException catch (error) {
    // 安装器没启动时用弹窗明确告知原因（toast 一闪而过容易被忽略）
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: context.appColors.surface,
          title: Text(
            '安装未启动',
            style: TextStyle(fontSize: 16, color: context.appColors.textPrimary),
          ),
          content: Text(
            '${error.message}\n\n安装包已下载到本地，无需重新下载；处理完后可在设置页点「检查更新」再次触发安装。',
            style: TextStyle(
              color: context.appColors.textSecondary,
              fontSize: 13,
              height: 1.5,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('知道了', style: TextStyle(color: context.appColors.textSecondary)),
            ),
          ],
        );
      },
    );
  }
}

/// 更新图标气泡，确认弹窗与下载弹窗共用
class _Badge extends StatelessWidget {
  const _Badge({this.icon = Icons.system_update_alt, required this.accent});

  final IconData icon;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 20, color: accent),
    );
  }
}

/// `v1.0.10 (11) → v1.0.11`：一眼看出要从哪个版本升到哪个版本
class _VersionFlow extends StatelessWidget {
  const _VersionFlow({required this.from, required this.to, required this.accent});

  final String from;
  final String to;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    TextStyle style(Color color) => TextStyle(fontSize: 13, color: color);

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Text(from, style: style(context.appColors.textSecondary)),
        Icon(
          Icons.arrow_forward_rounded,
          size: 14,
          color: context.appColors.textSecondary,
        ),
        Text('v$to', style: style(accent)),
      ],
    );
  }
}

/// 下载进度对话框：完成后返回 APK 本地路径，取消 / 失败返回 null
class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({
    required this.service,
    required this.info,
    required this.from,
    required this.accent,
  });

  final UpdateService service;
  final UpdateInfo info;

  /// 当前版本文案，进度条上方显示升级路径用
  final String from;
  final Color accent;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  /// 当前这次下载的取消令牌；重试时会换一个新的（旧的已作废）
  CancelToken _token = CancelToken();
  DownloadProgress _progress = const DownloadProgress(
    received: 0,
    total: 0,
    speed: 0,
  );
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  void _cancel() {
    if (!_token.isCancelled) _token.cancel();
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _progress = const DownloadProgress(received: 0, total: 0, speed: 0);
    });
    final token = CancelToken();
    _token = token;
    try {
      final path = await widget.service.download(
        widget.info,
        cancelToken: token,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (mounted) Navigator.of(context).pop(path);
    } on UpdateException catch (error) {
      if (!mounted) return;
      // 用户主动取消时静默关闭，其余情况在弹窗内展示原因并可重试
      if (token.isCancelled) {
        Navigator.of(context).pop();
        return;
      }
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final fraction = _progress.fraction;
    final accent = widget.accent;

    return AlertDialog(
      backgroundColor: context.appColors.surface,
      title: Row(
        children: [
          _Badge(
            icon: error == null
                ? Icons.download_rounded
                : Icons.error_outline_rounded,
            accent: accent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              error == null ? '正在下载安装包' : '下载未完成',
              style: TextStyle(fontSize: 16, color: context.appColors.textPrimary),
            ),
          ),
          if (error == null && fraction != null)
            Text(
              '${(fraction * 100).toStringAsFixed(0)}%',
              style: TextStyle(fontSize: 16, color: accent),
            ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _VersionFlow(from: widget.from, to: widget.info.versionName, accent: accent),
          const SizedBox(height: 14),
          if (error == null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 8,
                backgroundColor: context.appColors.divider,
                valueColor: AlwaysStoppedAnimation(accent),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _progress.total > 0
                  ? '${_formatBytes(_progress.received)} / ${_formatBytes(_progress.total)}'
                  : _formatBytes(_progress.received),
              style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 2),
            Text(
              _detailText(fraction),
              style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
            ),
          ] else
            Text(
              error,
              style: TextStyle(
                color: context.appColors.textSecondary,
                fontSize: 13,
                height: 1.5,
              ),
            ),
        ],
      ),
      actions: [
        if (error == null)
          TextButton(
            onPressed: () {
              _cancel();
              Navigator.of(context).pop();
            },
            child: Text('取消', style: TextStyle(color: context.appColors.textSecondary)),
          )
        else ...[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('关闭', style: TextStyle(color: context.appColors.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: accent),
            onPressed: _start,
            child: const Text('重试'),
          ),
        ],
      ],
    );
  }

  /// 第二行小字：速率 + 剩余时间，没测出来时退回状态文案
  String _detailText(double? fraction) {
    if (fraction == null) return '正在获取安装包…';
    if (_progress.speed <= 0) return '准备中…';
    final remaining = _progress.remaining;
    final speed = '${_formatBytes(_progress.speed.round())}/s';
    return remaining == null
        ? '$speed · 剩余时间计算中'
        : '$speed · 剩余 ${_formatDuration(remaining)}';
  }
}

/// 文件大小格式化：1.2 MB
String _formatBytes(int bytes) {
  if (bytes <= 0) return '';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100 || unit == 0
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

/// 时长格式化：03:24 / 1:02:03
String _formatDuration(Duration duration) {
  if (duration <= Duration.zero) return '00:00';
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}
