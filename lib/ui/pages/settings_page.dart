import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/db/database.dart';
import '../../data/repositories/library_scanner.dart' show ScanFailure, ScanResult, ScanSuccess;
import '../../data/services/update_service.dart';
import '../../state/library_provider.dart';
import '../../state/search_provider.dart';
import '../../state/settings_provider.dart';
import '../../state/update_provider.dart';
import '../widgets/brand_logo.dart';
import '../widgets/update_dialog.dart';
import 'equalizer_page.dart';

/// 设置页（深色紧凑风格分组卡片）：外观（主题 + 强调色）、音频（均衡器入口）、
/// 曲库与文件夹（已授权文件夹 + 扫描）、搜索历史、关于。
///
/// - [embedded] = true 时作为首页 Tab 内容嵌入，不显示 AppBar 返回箭头；
/// - 单独打开时使用带「设置」标题的 AppBar。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(appearanceProvider);
    final accent = ref.watch(accentColorProvider);
    final appearanceNotifier = ref.read(appearanceProvider.notifier);
    final folders = ref.watch(savedFoldersProvider);
    final history = ref.watch(searchHistoryProvider);

    final content = ListView(
      padding: EdgeInsets.only(top: embedded ? 2 : 6, bottom: 132),
      children: [
        // ------------------------------------------------------------------
        // 外观
        // ------------------------------------------------------------------
        const _GroupTitle('外观'),
        _SettingsCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('主题模式', style: TextStyle(color: context.appColors.textSecondary, fontSize: 12.5)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in const {
                      ThemeMode.system: '跟随系统',
                      ThemeMode.dark: '深色',
                      ThemeMode.light: '浅色',
                    }.entries)
                      ChoiceChip(
                        label: Text(entry.value),
                        selected: appearance.themeMode == entry.key,
                        selectedColor: accent.withValues(alpha: 0.28),
                        onSelected: (_) => appearanceNotifier.setThemeMode(entry.key),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text('强调色', style: TextStyle(color: context.appColors.textSecondary, fontSize: 12.5)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in AccentPreset.values)
                      ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: preset.accent,
                          radius: 8,
                        ),
                        label: Text(preset.label),
                        selected: appearance.accent == preset,
                        selectedColor: preset.accent.withValues(alpha: 0.28),
                        onSelected: (_) => appearanceNotifier.setAccent(preset),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '当前：${appearance.accent.label} · ${_themeLabel(appearance.themeMode)}',
                  style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ),

        // ------------------------------------------------------------------
        // 音频
        // ------------------------------------------------------------------
        const _GroupTitle('音频'),
        _SettingsCard(
          child: ListTile(
            leading: Icon(Icons.equalizer_rounded, color: accent),
            title: Text('均衡器', style: TextStyle(color: context.appColors.textPrimary)),
            subtitle: Text(
              '设备频段 · 预设 · 低音增强 · 混响',
              style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
            ),
            trailing: Icon(Icons.chevron_right_rounded, color: context.appColors.textMuted),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const EqualizerPage()),
            ),
          ),
        ),

        // ------------------------------------------------------------------
        // 曲库与文件夹
        // ------------------------------------------------------------------
        const _GroupTitle('曲库与文件夹'),
        _SettingsCard(
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.refresh_rounded, color: accent),
                title: Text('扫描本地音乐', style: TextStyle(color: context.appColors.textPrimary)),
                subtitle: Text(
                  '重新扫描系统媒体库与已授权文件夹',
                  style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
                ),
                onTap: () async {
                  final result = await ref.read(libraryProvider.notifier).scanAll();
                  if (!context.mounted) return;
                  _showSnack(context, _scanResultMessage(result));
                },
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              _FoldersSection(folders: folders, accent: accent),
            ],
          ),
        ),

        // ------------------------------------------------------------------
        // 搜索历史
        // ------------------------------------------------------------------
        const _GroupTitle('搜索历史'),
        _SettingsCard(
          child: ListTile(
            leading: Icon(Icons.history_rounded, color: context.appColors.textSecondary),
            title: Text('清空搜索历史', style: TextStyle(color: context.appColors.textPrimary)),
            subtitle: Text(
              history.isEmpty ? '暂无搜索历史' : '已保存 ${history.length} 条最近搜索',
              style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
            ),
            enabled: history.isNotEmpty,
            onTap: history.isEmpty
                ? null
                : () async {
                    await ref.read(searchHistoryProvider.notifier).clear();
                    if (context.mounted) _showSnack(context, '已清空搜索历史');
                  },
          ),
        ),

        // ------------------------------------------------------------------
        // 更新
        // ------------------------------------------------------------------
        const _GroupTitle('更新'),
        _SettingsCard(
          child: Column(
            children: [
              const _UpdateProxySection(),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                leading: Icon(Icons.system_update_alt_rounded, color: accent),
                title: Text('检查更新', style: TextStyle(color: context.appColors.textPrimary)),
                subtitle: Text(
                  '检查服务器是否有新版本',
                  style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
                ),
                trailing: Icon(Icons.chevron_right_rounded, color: context.appColors.textMuted),
                onTap: () => _checkUpdate(context, ref),
              ),
            ],
          ),
        ),

        // ------------------------------------------------------------------
        // 关于
        // ------------------------------------------------------------------
        const _GroupTitle('关于'),
        _SettingsCard(
          child: ListTile(
            leading: Icon(Icons.info_outline_rounded, color: context.appColors.textSecondary),
            title: Text('关于 $kAppName', style: TextStyle(color: context.appColors.textPrimary)),
            subtitle: Text(
              '版本 $kAppVersion',
              style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
            ),
            trailing: Icon(Icons.chevron_right_rounded, color: context.appColors.textMuted),
            onTap: () => showAboutWPlayerDialog(context),
          ),
        ),
      ],
    );

    if (embedded) return content;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: content,
    );
  }

  static String _themeLabel(ThemeMode mode) => switch (mode) {
        ThemeMode.system => '跟随系统',
        ThemeMode.dark => '深色',
        ThemeMode.light => '浅色',
      };

  static String _scanResultMessage(ScanResult result) => switch (result) {
        ScanSuccess(:final count) when count > 0 => '已扫描 $count 首曲目',
        ScanSuccess() => '扫描完成，但没有找到音乐',
        ScanFailure(:final reason) => '$reason',
      };

  static void _showSnack(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  static Future<void> _checkUpdate(BuildContext context, WidgetRef ref) async {
    await ref.read(updateProxyProvider.notifier).ensureLoaded();
    if (!context.mounted) return;
    final service = ref.read(updateServiceProvider);
    final accent = ref.read(accentColorProvider);
    _showSnack(context, '正在检查更新…');
    try {
      final info = await service.check();
      if (!context.mounted) return;
      if (info == null) {
        _showSnack(context, '已是最新版本');
        return;
      }
      await showUpdateDialog(context, service, info, accent: accent);
    } on UpdateException catch (error) {
      if (context.mounted) _showSnack(context, error.message);
    } catch (error) {
      if (context.mounted) _showSnack(context, '检查更新失败：$error');
    }
  }
}

class _UpdateProxySection extends ConsumerStatefulWidget {
  const _UpdateProxySection();

  @override
  ConsumerState<_UpdateProxySection> createState() => _UpdateProxySectionState();
}

class _UpdateProxySectionState extends ConsumerState<_UpdateProxySection> {
  late final TextEditingController _urlController;
  late final FocusNode _urlFocus;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: ref.read(updateProxyProvider).url);
    _urlFocus = FocusNode()..addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _urlFocus.removeListener(_onFocusChange);
    _urlFocus.dispose();
    _urlController.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (_urlFocus.hasFocus) return;
    final trimmed = _urlController.text.trim();
    final url = trimmed.isEmpty ? kDefaultUpdateProxyUrl : trimmed;
    if (_urlController.text != url) _urlController.text = url;
    if (url != ref.read(updateProxyProvider).url) {
      ref.read(updateProxyProvider.notifier).setUrl(url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final proxy = ref.watch(updateProxyProvider);
    final accent = ref.watch(accentColorProvider);
    ref.listen<UpdateProxyState>(updateProxyProvider, (_, next) {
      if (next.url != _urlController.text && !_urlFocus.hasFocus) {
        _urlController.text = next.url;
      }
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          secondary: Icon(Icons.vpn_lock_rounded, color: accent),
          title: Text('使用代理', style: TextStyle(color: context.appColors.textPrimary)),
          subtitle: Text(
            '检查更新与下载安装包时使用代理，默认关闭',
            style: TextStyle(color: context.appColors.textSecondary, fontSize: 12),
          ),
          value: proxy.enabled,
          onChanged: (value) =>
              ref.read(updateProxyProvider.notifier).setEnabled(value),
        ),
        const Divider(height: 1, indent: 16, endIndent: 16),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '代理地址',
                style: TextStyle(color: context.appColors.textSecondary, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _urlController,
                focusNode: _urlFocus,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onChanged: (value) =>
                    ref.read(updateProxyProvider.notifier).setUrl(value),
                onSubmitted: (_) => _urlFocus.unfocus(),
                style: TextStyle(color: context.appColors.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText: kDefaultUpdateProxyUrl,
                  hintStyle: TextStyle(color: context.appColors.textMuted, fontSize: 13),
                  isDense: true,
                  prefixIcon: Icon(Icons.link_rounded, size: 18, color: accent),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '开启后，GitHub 链接会拼接到该代理地址后访问，失败时自动回退直连。',
                style: TextStyle(
                  color: context.appColors.textMuted,
                  fontSize: 11.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FoldersSection extends ConsumerWidget {
  const _FoldersSection({required this.folders, required this.accent});

  final AsyncValue<List<SafFolder>> folders;
  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return folders.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(12),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.all(12),
        child: Text('读取已授权文件夹失败：$e',
            style: TextStyle(color: context.appColors.textSecondary)),
      ),
      data: (list) {
        if (list.isEmpty) {
          return Padding(
            padding: EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '已授权的文件夹',
                  style: TextStyle(color: context.appColors.textPrimary, fontSize: 13.5),
                ),
                SizedBox(height: 3),
                Text(
                  '还没有保存的文件夹。在曲库页点「更多」→「添加文件夹」后，授权过的文件夹会保存在这里，'
                  '之后每次刷新/扫描都会自动重新扫描这些文件夹，无需再次授权。',
                  style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5, height: 1.45),
                ),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: Text(
                '已授权的文件夹',
                style: TextStyle(color: context.appColors.textPrimary, fontSize: 13.5),
              ),
            ),
            for (final f in list)
              ListTile(
                leading: Icon(Icons.folder_outlined, color: accent),
                title: Text(
                  f.displayName.isEmpty ? f.uri : f.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.appColors.textPrimary),
                ),
                subtitle: Text(
                  f.uri,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.appColors.textMuted, fontSize: 11),
                ),
                trailing: IconButton(
                  tooltip: '移除',
                  icon: Icon(Icons.delete_outline, color: context.appColors.textSecondary),
                  onPressed: () => _removeFolder(context, ref, f),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(14, 2, 14, 8),
              child: Text(
                '刷新曲库时会自动重新扫描以上文件夹；权限被系统撤销的文件夹会被自动移除。',
                style: TextStyle(color: context.appColors.textMuted, fontSize: 11.5),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _removeFolder(BuildContext context, WidgetRef ref, SafFolder folder) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移除已授权的文件夹'),
        content: Text(
          '移除后刷新曲库时不再自动扫描“${folder.displayName.isEmpty ? folder.uri : folder.displayName}”。'
          '已入库的曲目不会被删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(libraryProvider.notifier).forgetSavedFolder(folder.uri);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已移除保存的文件夹')),
      );
    }
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Text(
        title,
        style: TextStyle(
          color: context.appColors.textSecondary,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Material(
        color: context.appColors.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.appColors.divider.withValues(alpha: 0.6)),
          ),
          child: child,
        ),
      ),
    );
  }
}
