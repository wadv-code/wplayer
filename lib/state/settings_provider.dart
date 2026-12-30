import 'package:flutter/material.dart' show Color, ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/services/update_service.dart' show kDefaultUpdateProxyUrl;

/// 可选的强调色预设：名称 + 主强调色 + 次强调色 + 深色底色（用于渐变/动态背景）。
enum AccentPreset {
  cyan('青蓝', Color(0xFF29B6F6), Color(0xFF4DD0E1), Color(0xFF1EA8F5)),
  violet('霓裳紫', Color(0xFFB388FF), Color(0xFFE040FB), Color(0xFF7C4DFF)),
  coral('珊瑚橙', Color(0xFFFF8A65), Color(0xFFFFB74D), Color(0xFFF4511E)),
  emerald('翡翠绿', Color(0xFF4DB6AC), Color(0xFF81C784), Color(0xFF00897B)),
  rose('玫红', Color(0xFFF06292), Color(0xFFFF80AB), Color(0xFFD81B60));

  const AccentPreset(this.label, this.accent, this.accentLight, this.accentDim);

  final String label;
  final Color accent;
  final Color accentLight;
  final Color accentDim;

  static AccentPreset parse(String? name) {
    for (final p in AccentPreset.values) {
      if (p.name == name) return p;
    }
    return AccentPreset.cyan;
  }
}

/// 保存主题选择与强调色的设置存储抽象（默认由 `AppSettings` 表实现；测试可注入内存实现）。
abstract class SettingsStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// 仅内存的设置存储（测试 / 无数据库时兜底，不持久化）。
class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([Map<String, String>? initial]) : values = {...?initial};

  final Map<String, String> values;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

/// 键值设置存储实现：直接读写 drift 的 app_settings 表。
class DbSettingsStore implements SettingsStore {
  DbSettingsStore(this._read, this._write);

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String value) _write;

  @override
  Future<String?> read(String key) => _read(key);

  @override
  Future<void> write(String key, String value) => _write(key, value);
}

const kSettingTheme = 'ui.theme';
const kSettingAccent = 'ui.accent';
const kSettingUpdateProxyEnabled = 'update.proxy.enabled';
const kSettingUpdateProxyUrl = 'update.proxy.url';

/// 应用外观状态：主题模式（跟随系统/深色/浅色）+ 强调色预设。
class AppearanceState {
  const AppearanceState({
    this.themeMode = ThemeMode.dark,
    this.accent = AccentPreset.cyan,
  });

  final ThemeMode themeMode;
  final AccentPreset accent;

  AppearanceState copyWith({ThemeMode? themeMode, AccentPreset? accent}) =>
      AppearanceState(
        themeMode: themeMode ?? this.themeMode,
        accent: accent ?? this.accent,
      );
}

/// 设置存储 provider：main.dart 注入数据库实现，测试默认内存实现。
final settingsStoreProvider = Provider<SettingsStore>((ref) => MemorySettingsStore());

class AppearanceNotifier extends Notifier<AppearanceState> {
  @override
  AppearanceState build() {
    Future.microtask(_load);
    return const AppearanceState();
  }

  Future<void> _load() async {
    final store = ref.read(settingsStoreProvider);
    try {
      final t = await store.read(kSettingTheme);
      final a = await store.read(kSettingAccent);
      if (!ref.mounted) return;
      state = AppearanceState(
        themeMode: switch (t) {
          'light' => ThemeMode.light,
          'system' => ThemeMode.system,
          _ => ThemeMode.dark,
        },
        accent: AccentPreset.parse(a),
      );
    } catch (_) {
      // 读取失败保持默认外观。
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    try {
      await ref.read(settingsStoreProvider).write(kSettingTheme, mode.name);
    } catch (_) {}
  }

  Future<void> setAccent(AccentPreset accent) async {
    state = state.copyWith(accent: accent);
    try {
      await ref.read(settingsStoreProvider).write(kSettingAccent, accent.name);
    } catch (_) {}
  }
}

final appearanceProvider =
    NotifierProvider<AppearanceNotifier, AppearanceState>(AppearanceNotifier.new);

/// 更新代理设置：开关默认关闭，代理地址可编辑。
class UpdateProxyState {
  const UpdateProxyState({
    this.enabled = false,
    this.url = kDefaultUpdateProxyUrl,
  });

  final bool enabled;
  final String url;

  UpdateProxyState copyWith({bool? enabled, String? url}) => UpdateProxyState(
        enabled: enabled ?? this.enabled,
        url: url ?? this.url,
      );
}

class UpdateProxyNotifier extends Notifier<UpdateProxyState> {
  Future<void>? _loadFuture;

  @override
  UpdateProxyState build() {
    _loadFuture = _load();
    return const UpdateProxyState();
  }

  /// 等待已保存的代理设置加载完成（用于启动检查更新前避免读到默认值）。
  Future<void> ensureLoaded() => _loadFuture ??= _load();

  Future<void> _load() async {
    final store = ref.read(settingsStoreProvider);
    try {
      final enabled = await store.read(kSettingUpdateProxyEnabled);
      final url = await store.read(kSettingUpdateProxyUrl);
      if (!ref.mounted) return;
      state = UpdateProxyState(
        enabled: enabled == 'true',
        url: url ?? kDefaultUpdateProxyUrl,
      );
    } catch (_) {
      // 读取失败保持默认：关闭代理、使用默认地址。
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = state.copyWith(enabled: enabled);
    try {
      await ref
          .read(settingsStoreProvider)
          .write(kSettingUpdateProxyEnabled, enabled ? 'true' : 'false');
    } catch (_) {}
  }

  Future<void> setUrl(String url) async {
    state = state.copyWith(url: url);
    try {
      await ref.read(settingsStoreProvider).write(kSettingUpdateProxyUrl, url);
    } catch (_) {}
  }
}

final updateProxyProvider =
    NotifierProvider<UpdateProxyNotifier, UpdateProxyState>(UpdateProxyNotifier.new);

/// 运行时生效的强调色（默认青蓝）；页面里的固定强调色请优先通过 `context.accent` 或
/// `accentColorProvider` 获取，以便主题切换立即生效。
final accentColorProvider = Provider<Color>(
  (ref) => ref.watch(appearanceProvider.select((s) => s.accent.accent)),
);

/// 次强调色（渐变/高亮），随强调色预设变化。
final accentLightColorProvider = Provider<Color>(
  (ref) => ref.watch(appearanceProvider.select((s) => s.accent.accentLight)),
);

/// 深强调色（动态背景渐变的一端），随强调色预设变化。
final accentDimColorProvider = Provider<Color>(
  (ref) => ref.watch(appearanceProvider.select((s) => s.accent.accentDim)),
);
