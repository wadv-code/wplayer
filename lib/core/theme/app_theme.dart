import 'package:flutter/material.dart';

/// wPlayer 色板：深色基底 + 青蓝强调色（强调色可按设置里的预设覆盖）。
class AppColors {
  AppColors._();

  static const background = Color(0xFF0E1116);
  static const surface = Color(0xFF161B22);
  static const surfaceHigh = Color(0xFF1E2630);
  static const accent = Color(0xFF29B6F6);
  static const accentDim = Color(0xFF1B7FA8);
  static const textPrimary = Color(0xFFE6EDF3);
  static const textSecondary = Color(0xFF9BA7B4);
  static const textMuted = Color(0xFF6B7684);
  static const divider = Color(0xFF232B36);
  static const accentLight = Color(0xFF4DD0E1);
  static const brandBackground = Color(0xFF0B0E12);
}

/// 浅色主题下的中性色（深色主题继续使用 [AppColors]）。
class LightColors {
  LightColors._();

  static const background = Color(0xFFF5F7FA);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceHigh = Color(0xFFE9EEF4);
  static const textPrimary = Color(0xFF12171D);
  static const textSecondary = Color(0xFF4A5562);
  static const textMuted = Color(0xFF6B7684);
  static const divider = Color(0xFFD8DFE8);
  static const brandBackground = Color(0xFFF0F5FA);
}

/// 随主题明暗变化的一组语义色，通过 [BuildContext.appColors] 获取。
///
/// 深色模式沿用 [AppColors]，浅色模式使用 [LightColors]；强调色由主题的
/// `colorScheme.primary` 提供，切换强调色预设时自动更新。
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.accent,
    required this.accentLight,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.divider,
    required this.brandBackground,
  });

  final Brightness brightness;
  final Color background;
  final Color surface;
  final Color surfaceHigh;
  final Color accent;
  final Color accentLight;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color divider;
  final Color brandBackground;

  bool get isDark => brightness == Brightness.dark;

  static const dark = AppPalette(
    brightness: Brightness.dark,
    background: AppColors.background,
    surface: AppColors.surface,
    surfaceHigh: AppColors.surfaceHigh,
    accent: AppColors.accent,
    accentLight: AppColors.accentLight,
    textPrimary: AppColors.textPrimary,
    textSecondary: AppColors.textSecondary,
    textMuted: AppColors.textMuted,
    divider: AppColors.divider,
    brandBackground: AppColors.brandBackground,
  );

  static const light = AppPalette(
    brightness: Brightness.light,
    background: LightColors.background,
    surface: LightColors.surface,
    surfaceHigh: LightColors.surfaceHigh,
    accent: AppColors.accent,
    accentLight: AppColors.accentLight,
    textPrimary: LightColors.textPrimary,
    textSecondary: LightColors.textSecondary,
    textMuted: LightColors.textMuted,
    divider: LightColors.divider,
    brandBackground: LightColors.brandBackground,
  );

  static AppPalette of(Brightness brightness, {Color? accent, Color? accentLight}) {
    final base = brightness == Brightness.dark ? dark : light;
    if (accent == null && accentLight == null) return base;
    return AppPalette(
      brightness: base.brightness,
      background: base.background,
      surface: base.surface,
      surfaceHigh: base.surfaceHigh,
      accent: accent ?? base.accent,
      accentLight: accentLight ?? base.accentLight,
      textPrimary: base.textPrimary,
      textSecondary: base.textSecondary,
      textMuted: base.textMuted,
      divider: base.divider,
      brandBackground: base.brandBackground,
    );
  }

  @override
  AppPalette copyWith({
    Brightness? brightness,
    Color? background,
    Color? surface,
    Color? surfaceHigh,
    Color? accent,
    Color? accentLight,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? divider,
    Color? brandBackground,
  }) {
    return AppPalette(
      brightness: brightness ?? this.brightness,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceHigh: surfaceHigh ?? this.surfaceHigh,
      accent: accent ?? this.accent,
      accentLight: accentLight ?? this.accentLight,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      divider: divider ?? this.divider,
      brandBackground: brandBackground ?? this.brandBackground,
    );
  }

  @override
  AppPalette lerp(covariant ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceHigh: Color.lerp(surfaceHigh, other.surfaceHigh, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentLight: Color.lerp(accentLight, other.accentLight, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      brandBackground: Color.lerp(brandBackground, other.brandBackground, t)!,
    );
  }
}

extension AppPaletteContext on BuildContext {
  /// 当前主题的语义色；未挂载 [AppPalette] 时回退深色（兼容旧测试）。
  AppPalette get appColors =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.dark;
}

ThemeData buildAppTheme({
  Color? accent,
  Color? accentLight,
  Brightness brightness = Brightness.dark,
}) {
  final accentColor = accent ?? AppColors.accent;
  final accentLightColor = accentLight ?? AppColors.accentLight;
  final isDark = brightness == Brightness.dark;
  final background = isDark ? AppColors.background : LightColors.background;
  final surface = isDark ? AppColors.surface : LightColors.surface;
  final surfaceHigh = isDark ? AppColors.surfaceHigh : LightColors.surfaceHigh;
  final textPrimary = isDark ? AppColors.textPrimary : LightColors.textPrimary;
  final textSecondary = isDark ? AppColors.textSecondary : LightColors.textSecondary;
  final palette = AppPalette.of(
    brightness,
    accent: accentColor,
    accentLight: accentLightColor,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: background,
    colorScheme: ColorScheme.fromSeed(
      seedColor: accentColor,
      brightness: brightness,
      surface: surface,
      primary: accentColor,
    ),
  );

  return base.copyWith(
    extensions: [palette],
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: textPrimary,
      elevation: 0,
      centerTitle: false,
      toolbarHeight: 46,
      titleSpacing: 12,
      iconTheme: IconThemeData(size: 22, color: textPrimary),
      actionsIconTheme: IconThemeData(size: 22, color: textPrimary),
      titleTextStyle: TextStyle(
        color: textPrimary,
        fontSize: 19,
        fontWeight: FontWeight.w600,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: accentColor.withValues(alpha: 0.18),
      height: 54,
      labelTextStyle: WidgetStateProperty.all(
        TextStyle(fontSize: 11, color: textSecondary),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accentColor,
      inactiveTrackColor: isDark ? AppColors.divider : LightColors.divider,
      thumbColor: accentColor,
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
    ),
    dividerTheme: DividerThemeData(
      color: isDark ? AppColors.divider : LightColors.divider,
      thickness: 0.5,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: textSecondary,
      textColor: textPrimary,
      dense: true,
      visualDensity: VisualDensity.compact,
      minVerticalPadding: 2,
      minLeadingWidth: 30,
      horizontalTitleGap: 10,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      titleTextStyle: TextStyle(color: textPrimary, fontSize: 14),
      subtitleTextStyle: TextStyle(color: textSecondary, fontSize: 11.5),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? accentColor : null,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? accentColor.withValues(alpha: 0.5)
            : null,
      ),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    chipTheme: base.chipTheme.copyWith(
      selectedColor: accentColor.withValues(alpha: 0.25),
      backgroundColor: surfaceHigh.withValues(alpha: 0.7),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      labelStyle: TextStyle(fontSize: 12, color: textPrimary),
      secondaryLabelStyle: TextStyle(fontSize: 12, color: textSecondary),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: isDark ? AppColors.surfaceHigh : const Color(0xFF26303B),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
      actionTextColor: accentLightColor,
      behavior: SnackBarBehavior.floating,
      insetPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accentColor,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: textPrimary,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(fontSize: 13.5),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accentColor,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titleTextStyle: TextStyle(
        color: textPrimary,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: TextStyle(color: textSecondary, fontSize: 13.5, height: 1.4),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: accentColor),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      hintStyle: TextStyle(color: textSecondary, fontSize: 13),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: accentColor),
      ),
      enabledBorder: UnderlineInputBorder(
        borderSide: BorderSide(
          color: isDark ? AppColors.divider : LightColors.divider,
        ),
      ),
    ),
    textTheme: base.textTheme.apply(
      bodyColor: textPrimary,
      displayColor: textPrimary,
    ),
  );
}
