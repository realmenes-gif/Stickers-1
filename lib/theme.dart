import 'package:flutter/material.dart';

/// Colores propios de la app que no caben en ColorScheme.
@immutable
class SLColors extends ThemeExtension<SLColors> {
  const SLColors({
    required this.card,
    required this.line,
    required this.tile,
    required this.muted,
    required this.soft,
    required this.chip,
    required this.chipText,
    required this.accentText,
    required this.violet,
    required this.checker,
  });

  final Color card, line, tile, muted, soft, chip, chipText, accentText, violet, checker;

  static const dark = SLColors(
    card: Color(0xFF1F1D25),
    line: Color(0xFF2E2B36),
    tile: Color(0xFF2A2731),
    muted: Color(0xFFA9A5B4),
    soft: Color(0xFFD7D3E0),
    chip: Color(0xFF2D2647),
    chipText: Color(0xFFC9BEFF),
    accentText: Color(0xFFB7C6AD),
    violet: Color(0xFF9B87F5),
    checker: Color(0xFF33303B),
  );

  static const light = SLColors(
    card: Color(0xFFFFFFFF),
    line: Color(0xFFE3E0E8),
    tile: Color(0xFFEEECF2),
    muted: Color(0xFF5F5B68),
    soft: Color(0xFF36333E),
    chip: Color(0xFFECE7FF),
    chipText: Color(0xFF4732B5),
    accentText: Color(0xFF55664B),
    violet: Color(0xFF6B52DE),
    checker: Color(0xFFDEDBE5),
  );

  static SLColors of(BuildContext context) => Theme.of(context).extension<SLColors>()!;

  @override
  SLColors copyWith() => this;

  @override
  SLColors lerp(ThemeExtension<SLColors>? other, double t) =>
      (other is SLColors && t > 0.5) ? other : this;
}

// Color principal: verde grisáceo (salvia).
const lime = Color(0xFFA3B49A);
const ink = Color(0xFF141318);
const recordRed = Color(0xFFE5482A);

ThemeData buildTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final c = isDark ? SLColors.dark : SLColors.light;
  final bg = isDark ? const Color(0xFF141318) : const Color(0xFFF6F5F2);
  final fg = isDark ? const Color(0xFFF4F2F7) : const Color(0xFF17161B);

  final scheme = ColorScheme(
    brightness: brightness,
    primary: lime,
    onPrimary: ink,
    secondary: c.violet,
    onSecondary: Colors.white,
    error: recordRed,
    onError: Colors.white,
    surface: bg,
    onSurface: fg,
    surfaceContainerHighest: c.tile,
    outline: c.line,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    extensions: [c],
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: fg, displayColor: fg),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: fg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: fg),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.violet, width: 2)),
      labelStyle: TextStyle(color: c.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: lime,
        foregroundColor: ink,
        minimumSize: const Size.fromHeight(56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        minimumSize: const Size(44, 44),
        side: BorderSide(color: c.line),
        backgroundColor: c.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: isDark ? lime : const Color(0xFF6B7D60),
      thumbColor: isDark ? lime : const Color(0xFF6B7D60),
      inactiveTrackColor: c.line,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
