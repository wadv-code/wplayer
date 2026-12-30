import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 我的歌单名称输入弹窗（新建 / 重命名共用）。
Future<String?> promptPlaylistName(
  BuildContext context, {
  required String title,
  required String confirm,
  String initial = '',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: context.appColors.surface,
      title: Text(title, style: TextStyle(color: context.appColors.textPrimary)),
      content: TextField(
        controller: controller,
        autofocus: true,
        style: TextStyle(color: context.appColors.textPrimary),
        decoration: InputDecoration(
          hintText: '我的歌单名称',
          hintStyle: TextStyle(color: context.appColors.textMuted),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: context.appColors.accent),
          ),
        ),
        onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(controller.text),
          child: Text(confirm),
        ),
      ],
    ),
  );
}

/// 统一的底部弹窗圆角 + 表面色。
ShapeBorder sheetShape() => const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    );

/// 弹窗标题栏（小把手 + 标题）。
class SheetHeader extends StatelessWidget {
  const SheetHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32,
            height: 3,
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: context.appColors.divider,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.appColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ],
      ),
    );
  }
}

/// 显示一条全局 SnackBar（替换当前条，避免排队延迟）。
void showAppSnack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(message)));
}
