import 'package:flutter/material.dart';

class AppPalette {
  const AppPalette({
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.emerald,
    required this.cyan,
    required this.amber,
    required this.coral,
    required this.slate,
  });

  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color emerald;
  final Color cyan;
  final Color amber;
  final Color coral;
  final Color slate;

  static const dark = AppPalette(
    bg: Color(0xFF0A0E14),
    surface: Color(0xFF111722),
    surfaceElevated: Color(0xFF182130),
    border: Color(0xFF253247),
    textPrimary: Color(0xFFE6EDF7),
    textSecondary: Color(0xFFA9B7CB),
    textMuted: Color(0xFF6E7F97),
    emerald: Color(0xFF22C55E),
    cyan: Color(0xFF38BDF8),
    amber: Color(0xFFF59E0B),
    coral: Color(0xFFFB7185),
    slate: Color(0xFF64748B),
  );

  static const light = AppPalette(
    bg: Color(0xFFF3F5F9),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFF8FAFC),
    border: Color(0xFFD9E1EC),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF334155),
    textMuted: Color(0xFF64748B),
    emerald: Color(0xFF16A34A),
    cyan: Color(0xFF0284C7),
    amber: Color(0xFFD97706),
    coral: Color(0xFFE11D48),
    slate: Color(0xFF64748B),
  );

  Color forTone(String tone) {
    switch (tone) {
      case 'emerald':
      case 'ok':
        return emerald;
      case 'cyan':
        return cyan;
      case 'amber':
      case 'warn':
        return amber;
      case 'coral':
      case 'error':
        return coral;
      default:
        return slate;
    }
  }
}

class AppTheme {
  static const List<String> uiFontFallback = [
    'Microsoft YaHei UI',
    'Segoe UI',
    'PingFang SC',
    'sans-serif',
  ];

  static const List<String> monoFontFallback = [
    'Cascadia Mono',
    'JetBrains Mono',
    'Consolas',
    'monospace',
  ];

  static AppPalette paletteOf(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? AppPalette.dark
        : AppPalette.light;
  }

  static TextStyle mono(
    BuildContext context, {
    double size = 13,
    FontWeight weight = FontWeight.w500,
    Color? color,
  }) {
    final p = paletteOf(context);
    return TextStyle(
      fontFamily: 'Cascadia Mono',
      fontFamilyFallback: monoFontFallback,
      fontSize: size,
      fontWeight: weight,
      color: color ?? p.textPrimary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static ThemeData build(Brightness brightness) {
    final p = brightness == Brightness.dark ? AppPalette.dark : AppPalette.light;
    final scheme = ColorScheme.fromSeed(
      seedColor: p.cyan,
      brightness: brightness,
      surface: p.surface,
    ).copyWith(
      primary: p.cyan,
      secondary: p.emerald,
      error: p.coral,
      surface: p.surface,
      outline: p.border,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.bg,
      fontFamily: 'Segoe UI',
      fontFamilyFallback: uiFontFallback,
      dividerColor: p.border,
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: p.surface,
        indicatorColor: p.cyan.withValues(alpha: 0.16),
        selectedIconTheme: IconThemeData(color: p.cyan, size: 22),
        unselectedIconTheme: IconThemeData(color: p.textMuted, size: 22),
        selectedLabelTextStyle: TextStyle(
          color: p.textPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: uiFontFallback,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: p.textMuted,
          fontSize: 12,
          fontWeight: FontWeight.w500,
          fontFamilyFallback: uiFontFallback,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: p.cyan,
        inactiveTrackColor: p.border,
        thumbColor: p.cyan,
        overlayColor: p.cyan.withValues(alpha: 0.14),
        trackHeight: 4,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return p.textMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.emerald;
          return p.surfaceElevated;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.emerald;
          return p.border;
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.surfaceElevated,
        contentTextStyle: TextStyle(
          color: p.textPrimary,
          fontSize: 13,
          fontFamilyFallback: uiFontFallback,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: p.border),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
