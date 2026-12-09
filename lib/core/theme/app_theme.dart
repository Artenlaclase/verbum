import 'package:flutter/material.dart';

/// Sistema de diseño editorial, ecuménico y offline-first de Verbum 2.0 (Etapa 2.9 / Bloque 5B).
///
/// Modo Oscuro: negro carbón (`#101113`), superficie (`#1B1B1E`), dorado (`#D8B451`),
/// marfil (`#F6F1E5`) y verde salvia (`#849B88`).
/// Modo Claro: marfil (`#F6F1E5`), blanco cálido (`#FFFDF8`), dorado (`#B68D2C` / `#D8B451`)
/// y tinta cálida (`#1B1B1E`).
///
/// Tipografías 100% offline (sin descargas externas): serif editorial para textos
/// bíblicos y sans-serif limpia para controles e interfaz.
class AppTheme {
  AppTheme._();

  // Paleta Modo Oscuro
  static const Color darkBg = Color(0xFF101113);
  static const Color darkSurface = Color(0xFF1B1B1E);
  static const Color darkCard = Color(0xFF232428);
  static const Color primaryGold = Color(0xFFD8B451);
  static const Color ivoryText = Color(0xFFF6F1E5);
  static const Color sageAccent = Color(0xFF849B88);
  static const Color mutedIvory = Color(0xFFB8B2A6);

  // Paleta Modo Claro (marfil, blanco cálido y dorado)
  static const Color lightBg = Color(0xFFF6F1E5);
  static const Color lightSurface = Color(0xFFFFFDF8);
  static const Color lightCard = Color(0xFFEEE7D7);
  static const Color lightGold = Color(0xFFB68D2C);
  static const Color lightSage = Color(0xFF47624C);
  static const Color lightInk = Color(0xFF1B1B1E);
  static const Color lightMutedInk = Color(0xFF5A564D);

  // Alias conservado por compatibilidad con módulos existentes
  static const Color burgundyDeep = Color(0xFF5B1425);

  static const String serifFontFamily = 'Georgia';
  static const List<String> _serifFallback = <String>[
    'Merriweather',
    'Palatino Linotype',
    'Book Antiqua',
    'Times New Roman',
    'serif',
  ];

  static const String sansFontFamily = 'Segoe UI';
  static const List<String> _sansFallback = <String>[
    'Plus Jakarta Sans',
    'Inter',
    'Roboto',
    'Helvetica Neue',
    'sans-serif',
  ];

  /// Estilo tipográfico serif editorial 100% offline para textos bíblicos y citas.
  static TextStyle scriptureStyle({
    double fontSize = 20,
    double height = 1.68,
    Color? color,
    FontStyle fontStyle = FontStyle.normal,
    FontWeight fontWeight = FontWeight.w400,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: serifFontFamily,
      fontFamilyFallback: _serifFallback,
      fontSize: fontSize,
      height: height,
      color: color ?? ivoryText,
      fontStyle: fontStyle,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
    );
  }

  /// Estilo tipográfico sans-serif limpio 100% offline para controles e interfaz.
  static TextStyle uiStyle({
    double fontSize = 14,
    double height = 1.45,
    Color? color,
    FontWeight fontWeight = FontWeight.w500,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: sansFontFamily,
      fontFamilyFallback: _sansFallback,
      fontSize: fontSize,
      height: height,
      color: color,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
    );
  }

  static Color accentGold(Brightness brightness) =>
      brightness == Brightness.dark ? primaryGold : lightGold;

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      primaryColor: lightGold,
      scaffoldBackgroundColor: lightBg,
      colorScheme: const ColorScheme.light(
        primary: lightGold,
        secondary: sageAccent,
        surface: lightSurface,
        surfaceContainerHighest: lightCard,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: lightInk,
        outlineVariant: Color(0xFFDCD3BF),
      ),
      textTheme: TextTheme(
        headlineLarge: scriptureStyle(
          fontSize: 26,
          fontWeight: FontWeight.w700,
          color: lightInk,
          height: 1.3,
        ),
        headlineMedium: scriptureStyle(
          fontSize: 21,
          fontWeight: FontWeight.w600,
          color: lightInk,
          height: 1.35,
        ),
        titleLarge: scriptureStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: lightInk,
        ),
        titleMedium: uiStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: lightInk,
        ),
        bodyLarge: scriptureStyle(
          fontSize: 18,
          height: 1.7,
          color: lightInk,
        ),
        bodyMedium: uiStyle(
          fontSize: 14,
          height: 1.5,
          color: lightMutedInk,
        ),
        labelLarge: uiStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: lightInk,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: lightBg,
        foregroundColor: lightInk,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: scriptureStyle(
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: lightInk,
        ),
      ),
      cardTheme: CardThemeData(
        color: lightSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFFE2D9C4)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: lightCard,
        selectedColor: primaryGold.withValues(alpha: 0.24),
        labelStyle: uiStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: lightInk,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: lightGold,
          foregroundColor: lightSurface,
          textStyle: uiStyle(fontSize: 14, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: lightInk,
          side: BorderSide(color: lightGold.withValues(alpha: 0.55)),
          textStyle: uiStyle(fontSize: 14, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: lightSurface,
        selectedItemColor: lightGold,
        unselectedItemColor: Color(0xFF7B776F),
        type: BottomNavigationBarType.fixed,
        elevation: 6,
      ),
    );
  }

  static ThemeData get darkTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      primaryColor: primaryGold,
      scaffoldBackgroundColor: darkBg,
      colorScheme: const ColorScheme.dark(
        primary: primaryGold,
        secondary: sageAccent,
        surface: darkSurface,
        surfaceContainerHighest: darkCard,
        onPrimary: darkBg,
        onSecondary: darkBg,
        onSurface: ivoryText,
        outlineVariant: Color(0xFF2D2E33),
      ),
      textTheme: TextTheme(
        headlineLarge: scriptureStyle(
          fontSize: 26,
          fontWeight: FontWeight.w700,
          color: ivoryText,
          height: 1.3,
        ),
        headlineMedium: scriptureStyle(
          fontSize: 21,
          fontWeight: FontWeight.w600,
          color: ivoryText,
          height: 1.35,
        ),
        titleLarge: scriptureStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: ivoryText,
        ),
        titleMedium: uiStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: ivoryText,
        ),
        bodyLarge: scriptureStyle(
          fontSize: 18,
          height: 1.7,
          color: ivoryText,
        ),
        bodyMedium: uiStyle(
          fontSize: 14,
          height: 1.5,
          color: mutedIvory,
        ),
        labelLarge: uiStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: ivoryText,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: darkBg,
        foregroundColor: ivoryText,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: scriptureStyle(
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: ivoryText,
        ),
      ),
      cardTheme: CardThemeData(
        color: darkSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: ivoryText.withValues(alpha: 0.08)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: darkBg,
        selectedColor: primaryGold.withValues(alpha: 0.2),
        labelStyle: uiStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: ivoryText,
        ),
        side: BorderSide(color: ivoryText.withValues(alpha: 0.12)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primaryGold,
          foregroundColor: darkBg,
          textStyle: uiStyle(fontSize: 14, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ivoryText,
          side: BorderSide(color: primaryGold.withValues(alpha: 0.45)),
          textStyle: uiStyle(fontSize: 14, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: darkSurface,
        selectedItemColor: primaryGold,
        unselectedItemColor: Color(0xFF8B8880),
        type: BottomNavigationBarType.fixed,
        elevation: 0,
      ),
    );
  }
}
