import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'state/settings_provider.dart';
import 'ui/pages/home_page.dart';

/// 应用根组件。数据库与播放服务通过 ProviderScope 覆盖注入（见 main.dart）。
/// 主题模式（跟随系统 / 深色 / 浅色）与强调色由 [appearanceProvider] 驱动。
class WPlayerApp extends ConsumerWidget {
  const WPlayerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(appearanceProvider);
    final accent = appearance.accent;
    return MaterialApp(
      title: 'wPlayer',
      debugShowCheckedModeBanner: false,
      themeMode: appearance.themeMode,
      theme: buildAppTheme(
        accent: accent.accent,
        accentLight: accent.accentLight,
        brightness: Brightness.light,
      ),
      darkTheme: buildAppTheme(
        accent: accent.accent,
        accentLight: accent.accentLight,
        brightness: Brightness.dark,
      ),
      home: const HomePage(),
    );
  }
}
