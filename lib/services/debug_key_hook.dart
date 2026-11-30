import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'secure_settings_service.dart';

/// Phase 4 — DEBUG-ONLY real-key test hook (docs/PHASE4_NOTES.md).
///
/// The parent (coordinator) tests a real Google Live key on RunCloud
/// by launching the DEBUG app with an intent extra:
///
///   adb shell am start -n com.orailnoor.privateagent/.MainActivity \
///     --es google_live_api_key 'AIza...'
///
/// How it works:
/// - MainActivity keeps the extra in memory and answers it on the
///   `com.privateagent/accessibility` MethodChannel — but ONLY when
///   `BuildConfig.DEBUG` is true; release builds always answer null.
/// - This Dart side runs ONLY under `kDebugMode` (a compile-time
///   constant, so the whole path is tree-shaken out of release
///   builds). If a key is returned it is stored in secure storage so
///   the overlay isolate (which runs Live) can read it.
/// - "That debug run only": the injection is flagged in
///   SharedPreferences. On the next debug launch WITHOUT the extra,
///   the injected key is deleted again, so it never lingers as a
///   saved key. A key the user typed in Settings is never touched
///   (the flag is only set by an injection).
/// - There is NO UI field for pasting a key outside Settings, and
///   the release APK cannot accept an injected key at all.
class DebugLiveKeyHook {
  static const _channel = MethodChannel('com.privateagent/accessibility');
  static const _injectedFlagKey = 'debug_live_key_injected';

  static Future<void> applyIfDebug() async {
    // Compile-time guard: false (and eliminated) in release builds.
    if (!kDebugMode) return;
    String? key;
    try {
      key = await _channel.invokeMethod<String>('getDebugLiveApiKey');
    } catch (_) {
      key = null;
    }
    final prefs = await SharedPreferences.getInstance();
    if (key != null && key.isNotEmpty) {
      await SecureSettingsService.write(
        SecureSettingsService.googleLiveApiKeyKey,
        key,
      );
      await prefs.setBool(_injectedFlagKey, true);
      return;
    }
    if (prefs.getBool(_injectedFlagKey) == true) {
      // Previous debug run injected a key and this launch did not —
      // that key was for that run only.
      await SecureSettingsService.delete(
        SecureSettingsService.googleLiveApiKeyKey,
      );
      await prefs.remove(_injectedFlagKey);
    }
  }
}
