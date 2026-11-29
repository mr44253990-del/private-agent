import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// App themes (Phase 1 item (h)). A theme is a named pair of light + dark
/// [ThemeData] built from one parameter set, plus an avatar accent colour.
/// Persisted as `themeId` in SharedPreferences; applied live, no restart.
class AppTheme {
  final String id;
  final String name;
  final Color primary;
  final Color secondary;
  final Color lightScaffold;
  final Color darkScaffold;
  final Color darkSurface;
  final Color avatarAccent;

  const AppTheme({
    required this.id,
    required this.name,
    required this.primary,
    required this.secondary,
    required this.lightScaffold,
    required this.darkScaffold,
    required this.darkSurface,
    required this.avatarAccent,
  });

  ThemeData build({required Brightness brightness}) {
    final isDark = brightness == Brightness.dark;
    final primaryColor = isDark ? _lighten(primary, 0.12) : primary;
    final onSurface = isDark
        ? const Color(0xFFF8FAFC)
        : const Color(0xFF1E293B);
    return ThemeData(
      brightness: brightness,
      primaryColor: primaryColor,
      scaffoldBackgroundColor: isDark ? darkScaffold : lightScaffold,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: primaryColor,
        secondary: isDark ? _lighten(secondary, 0.15) : secondary,
        surface: isDark ? darkSurface : Colors.white,
        onSurface: onSurface,
        surfaceContainerHighest: isDark
            ? const Color(0xFF1E293B)
            : const Color(0xFFF1F5F9),
        error: Colors.redAccent,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onError: Colors.white,
      ),
      useMaterial3: true,
      appBarTheme: AppBarTheme(
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: onSurface,
        iconTheme: IconThemeData(color: onSurface),
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: isDark ? darkSurface : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: isDark
                ? const Color(0xFF243049).withOpacity(0.4)
                : const Color(0xFFE2E8F0),
            width: 1.2,
          ),
        ),
      ),
    );
  }

  static Color _lighten(Color c, double amount) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness + amount).clamp(0.0, 1.0)).toColor();
  }
}

class AppThemes {
  static const midnight = AppTheme(
    id: 'midnight',
    name: 'Midnight',
    primary: Color(0xFF4F46E5),
    secondary: Color(0xFF0EA5E9),
    lightScaffold: Color(0xFFF8FAFC),
    darkScaffold: Color(0xFF0B0F19),
    darkSurface: Color(0xFF151D30),
    avatarAccent: Color(0xFF4F46E5),
  );
  static const ocean = AppTheme(
    id: 'ocean',
    name: 'Ocean',
    primary: Color(0xFF0E7490),
    secondary: Color(0xFF06B6D4),
    lightScaffold: Color(0xFFF0F9FF),
    darkScaffold: Color(0xFF082A33),
    darkSurface: Color(0xFF0E3A45),
    avatarAccent: Color(0xFF06B6D4),
  );
  static const sunset = AppTheme(
    id: 'sunset',
    name: 'Sunset',
    primary: Color(0xFFEA580C),
    secondary: Color(0xFFF43F5E),
    lightScaffold: Color(0xFFFFF7ED),
    darkScaffold: Color(0xFF2B1210),
    darkSurface: Color(0xFF3D1B16),
    avatarAccent: Color(0xFFF43F5E),
  );
  static const forest = AppTheme(
    id: 'forest',
    name: 'Forest',
    primary: Color(0xFF15803D),
    secondary: Color(0xFF65A30D),
    lightScaffold: Color(0xFFF0FDF4),
    darkScaffold: Color(0xFF0C1F14),
    darkSurface: Color(0xFF14301F),
    avatarAccent: Color(0xFF22C55E),
  );

  static const List<AppTheme> all = [midnight, ocean, sunset, forest];

  static AppTheme byId(String? id) =>
      all.firstWhere((t) => t.id == id, orElse: () => midnight);
}
