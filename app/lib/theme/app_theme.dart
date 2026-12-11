import 'package:flutter/material.dart';

class AppPalette {
  const AppPalette({
    required this.bg,
    required this.chromeBg,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.border,
    required this.borderStrong,
    required this.ink,
    required this.ink2,
    required this.inkMuted,
    required this.charger,
    required this.chip,
    required this.battery,
    required this.good,
    required this.warn,
    required this.critical,
  });

  final Color bg;
  final Color chromeBg;
  final Color surface;
  final Color surface2;
  final Color surface3;
  final Color border;
  final Color borderStrong;
  final Color ink;
  final Color ink2;
  final Color inkMuted;

  /// Fixed colorblind-safe identity triad (matching design/proto/styles.css)
  final Color charger; // Warm orange: USB-C power / ACL1 / load curve
  final Color chip; // Cobalt blue: ISL9238C / laptop system load / battery V
  final Color battery; // Emerald teal: Battery net power / SOC

  /// Semantic status colors (always paired with icon + text)
  final Color good;
  final Color warn;
  final Color critical;

  static const dark = AppPalette(
    bg: Color(0xFF0F1216),
    chromeBg: Color(0xFF0A0C10),
    surface: Color(0xFF171B22),
    surface2: Color(0xFF1D222B),
    surface3: Color(0xFF252C38),
    border: Color(0xFF2A3240),
    borderStrong: Color(0xFF3D485C),
    ink: Color(0xFFEEF2F8),
    ink2: Color(0xFFA9B5C9),
    inkMuted: Color(0xFF76849C),
    charger: Color(0xFFF0803C),
    chip: Color(0xFF479BFF),
    battery: Color(0xFF14C5A2),
    good: Color(0xFF22C55E),
    warn: Color(0xFFF59E0B),
    critical: Color(0xFFF43F5E),
  );

  static const light = AppPalette(
    bg: Color(0xFFEEF2F6),
    chromeBg: Color(0xFFE4E9F0),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFF6F8FB),
    surface3: Color(0xFFEAF0F7),
    border: Color(0xFFD7E0EC),
    borderStrong: Color(0xFFBAC8DB),
    ink: Color(0xFF111827),
    ink2: Color(0xFF475569),
    inkMuted: Color(0xFF64748B),
    charger: Color(0xFFE8661D),
    chip: Color(0xFF257DE0),
    battery: Color(0xFF009E7E),
    good: Color(0xFF159447),
    warn: Color(0xFFCF7A08),
    critical: Color(0xFFD92D3F),
  );

  Color forTone(String tone) {
    switch (tone) {
      case 'good':
      case 'emerald':
      case 'ok':
        return good;
      case 'chip':
      case 'cyan':
      case 'info':
        return chip;
      case 'warn':
      case 'amber':
        return warn;
      case 'critical':
      case 'coral':
      case 'error':
        return critical;
      default:
        return inkMuted;
    }
  }
}

class AppTheme {
  static const List<String> uiFontFallback = [
    'Segoe UI Variable',
    'Segoe UI',
    'Microsoft YaHei UI',
    'PingFang SC',
    'sans-serif',
  ];

  static const List<String> monoFontFallback = [
    'Cascadia Mono',
    'JetBrains Mono',
    'Consolas',
    'Microsoft YaHei UI',
    'monospace',
  ];

  static AppPalette paletteOf(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? AppPalette.dark
        : AppPalette.light;
  }

  static TextStyle mono(
    BuildContext context, {
    double size = 12.5,
    FontWeight weight = FontWeight.w500,
    Color? color,
    double? height,
  }) {
    final p = paletteOf(context);
    return TextStyle(
      fontFamily: 'Cascadia Mono',
      fontFamilyFallback: monoFontFallback,
      fontSize: size,
      fontWeight: weight,
      color: color ?? p.ink,
      height: height,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static TextStyle ui(
    BuildContext context, {
    double size = 13.5,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? height,
  }) {
    final p = paletteOf(context);
    return TextStyle(
      fontFamily: 'Segoe UI',
      fontFamilyFallback: uiFontFallback,
      fontSize: size,
      fontWeight: weight,
      color: color ?? p.ink,
      height: height,
    );
  }

  static ThemeData build(Brightness brightness) {
    final p = brightness == Brightness.dark ? AppPalette.dark : AppPalette.light;
    final scheme = ColorScheme.fromSeed(
      seedColor: p.chip,
      brightness: brightness,
      surface: p.surface,
    ).copyWith(
      primary: p.chip,
      secondary: p.battery,
      error: p.critical,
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
      sliderTheme: SliderThemeData(
        activeTrackColor: p.chip,
        inactiveTrackColor: p.borderStrong.withValues(alpha: 0.45),
        thumbColor: p.chip,
        overlayColor: p.chip.withValues(alpha: 0.16),
        trackHeight: 4,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.surface3,
        contentTextStyle: TextStyle(color: p.ink, fontSize: 13),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: p.borderStrong),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: p.surface3,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: p.borderStrong),
        ),
        textStyle: TextStyle(color: p.ink, fontSize: 12),
      ),
    );
  }
}
