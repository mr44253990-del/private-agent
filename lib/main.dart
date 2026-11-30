import 'dart:developer';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'config/app_themes.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'overlay_main.dart';
import 'services/app_log.dart';
import 'services/debug_key_hook.dart';
import 'services/secure_settings_service.dart';

@pragma("vm:entry-point")
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        canvasColor: Colors.transparent,
        scaffoldBackgroundColor: Colors.transparent,
        cardColor: Colors.white,
        dialogBackgroundColor: Colors.transparent,
        primaryColor: const Color(0xFF4F46E5),
        useMaterial3: true,
        colorScheme: const ColorScheme.light(
          background: Colors.transparent,
          primary: Color(0xFF4F46E5),
          surface: Colors.white,
          onSurface: Color(0xFF1E293B),
          onPrimary: Colors.white,
        ),
      ),
      builder: (context, child) {
        return Container(color: Colors.transparent, child: child);
      },
      home: const OverlayApp(),
    ),
  );
}

final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.system);

/// Selected theme id (Midnight/Ocean/Sunset/Forest, Phase 1 item (h)).
/// Persisted as `themeId`; applied live with no restart.
final ValueNotifier<String> themeIdNotifier = ValueNotifier(
  AppThemes.midnight.id,
);

Future<void> setAppTheme(String themeId) async {
  themeIdNotifier.value = themeId;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('themeId', themeId);
}

void Function(String task)? onOverlayTask;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterOverlayWindow.overlayListener.listen((event) {
      log("Main app received overlay event", name: 'RakibAssistant');
      if (event is String && event.trim().isNotEmpty) {
        if (onOverlayTask != null) {
          onOverlayTask!(event.trim());
        } else {
          log("Overlay task received but no handler registered yet", name: 'RakibAssistant');
        }
      }
    });

  final prefs = await SharedPreferences.getInstance();
  final themeStr = prefs.getString('themeMode');
  if (themeStr == 'dark') {
    themeNotifier.value = ThemeMode.dark;
  } else {
    themeNotifier.value = ThemeMode.light;
  }
  themeIdNotifier.value = prefs.getString('themeId') ?? AppThemes.midnight.id;
  await AppLog.load();
  await SecureSettingsService.migrateLegacySecrets();
  // Phase 4: DEBUG-ONLY — picks up a Google Live key passed via the
  // launch intent extra (no-op, compiled out, in release builds).
  await DebugLiveKeyHook.applyIfDebug();

  final onboardingCompleted = prefs.getBool('onboarding_completed') ?? false;

  runApp(RakibAssistantApp(onboardingCompleted: onboardingCompleted));
}

class RakibAssistantApp extends StatelessWidget {
  final bool onboardingCompleted;
  const RakibAssistantApp({super.key, required this.onboardingCompleted});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, ThemeMode currentMode, child) {
        return ValueListenableBuilder<String>(
          valueListenable: themeIdNotifier,
          builder: (context, String themeId, child) {
            return MaterialApp(
              title: 'Rakib Assistant',
              debugShowCheckedModeBanner: false,
              themeMode: currentMode,
              theme: AppThemes.byId(
                themeId,
              ).build(brightness: Brightness.light),
              darkTheme: AppThemes.byId(
                themeId,
              ).build(brightness: Brightness.dark),
              home: onboardingCompleted
                  ? const HomeScreen()
                  : const OnboardingScreen(),
            );
          },
        );
      },
    );
  }
}
