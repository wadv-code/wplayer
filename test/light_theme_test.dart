import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/core/theme/app_theme.dart';

void main() {
  group('浅色主题适配', () {
    test('buildAppTheme 浅色使用 LightColors 与 AppPalette.light', () {
      final theme = buildAppTheme(brightness: Brightness.light);
      expect(theme.brightness, Brightness.light);
      expect(theme.scaffoldBackgroundColor, LightColors.background);
      expect(theme.colorScheme.surface, LightColors.surface);
      expect(theme.appBarTheme.backgroundColor, LightColors.background);
      expect(theme.appBarTheme.foregroundColor, LightColors.textPrimary);
      expect(theme.cardTheme.color, LightColors.surface);
      expect(theme.navigationBarTheme.backgroundColor, LightColors.surface);
      expect(theme.dividerTheme.color, LightColors.divider);
      expect(theme.dialogTheme.backgroundColor, LightColors.surface);

      final palette = theme.extension<AppPalette>();
      expect(palette, isNotNull);
      expect(palette!.brightness, Brightness.light);
      expect(palette.isDark, isFalse);
      expect(palette.background, LightColors.background);
      expect(palette.surface, LightColors.surface);
      expect(palette.surfaceHigh, LightColors.surfaceHigh);
      expect(palette.textPrimary, LightColors.textPrimary);
      expect(palette.textSecondary, LightColors.textSecondary);
      expect(palette.textMuted, LightColors.textMuted);
      expect(palette.divider, LightColors.divider);
    });

    test('buildAppTheme 深色仍使用 AppColors 与 AppPalette.dark', () {
      final theme = buildAppTheme();
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, AppColors.background);
      expect(theme.colorScheme.surface, AppColors.surface);
      expect(theme.dividerTheme.color, AppColors.divider);
      final palette = theme.extension<AppPalette>()!;
      expect(palette.isDark, isTrue);
      expect(palette.background, AppColors.background);
      expect(palette.textPrimary, AppColors.textPrimary);
    });

    test('AppPalette.of 按亮度选择并保留强调色', () {
      const accent = Color(0xFF00C853);
      const accentLight = Color(0xFF69F0AE);
      final light = AppPalette.of(
        Brightness.light,
        accent: accent,
        accentLight: accentLight,
      );
      expect(light.background, LightColors.background);
      expect(light.accent, accent);
      expect(light.accentLight, accentLight);

      final dark = AppPalette.of(Brightness.dark);
      expect(dark.background, AppColors.background);
      expect(dark.accent, AppColors.accent);
    });

    testWidgets('浅色主题下 context.appColors 与组件实际使用浅色配色', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final palette = context.appColors;
                return Column(
                  children: [
                    Container(
                      key: const Key('surface-box'),
                      color: palette.surface,
                      child: Text(
                        '浅色文字',
                        key: const Key('light-text'),
                        style: TextStyle(color: palette.textPrimary),
                      ),
                    ),
                    Text(
                      '次要文字',
                      key: const Key('secondary-text'),
                      style: TextStyle(color: palette.textSecondary),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, isNull);
      final scaffoldContext = tester.element(find.byType(Scaffold));
      expect(Theme.of(scaffoldContext).scaffoldBackgroundColor, LightColors.background);

      final box = tester.widget<Container>(find.byKey(const Key('surface-box')));
      expect(box.color, LightColors.surface);
      final text = tester.widget<Text>(find.byKey(const Key('light-text')));
      expect(text.style!.color, LightColors.textPrimary);
      final secondary = tester.widget<Text>(find.byKey(const Key('secondary-text')));
      expect(secondary.style!.color, LightColors.textSecondary);
    });

    testWidgets('未挂载 AppPalette 时回退深色且浅色 ThemeData 自带 palette', (tester) async {
      late AppPalette fallback;
      late AppPalette lightPalette;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Builder(
            builder: (context) {
              lightPalette = context.appColors;
              return Theme(
                data: ThemeData(),
                child: Builder(
                  builder: (innerContext) {
                    fallback = innerContext.appColors;
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        ),
      );
      expect(lightPalette.background, LightColors.background);
      expect(fallback.background, AppColors.background);
    });
  });
}
