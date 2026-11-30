import 'package:flutter/services.dart';

/// Phase 5 — native bridges that Android allows an app to do itself:
/// - Default-assistant status (RoleManager) + open the voice-input
///   settings screen where the user picks the assistant. Honest: the
///   app cannot set itself as default silently; it opens the system
///   screen and reports the real status. Never faked.
/// - All-files access (File Manager) status + open the system screen.
/// - The always-on Live microphone foreground service (start/stop).
/// - Whether the app was launched by the assistant (long-press home
///   via RakibVoiceInteractionService) so Home can auto-connect Live.
class NativeAssistant {
  static const _channel = MethodChannel('com.privateagent/accessibility');

  static Future<bool> isDefaultAssistant() async {
    try {
      return await _channel.invokeMethod<bool>('isDefaultAssistant') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openVoiceInputSettings() async {
    try {
      await _channel.invokeMethod('openVoiceInputSettings');
    } catch (_) {}
  }

  static Future<bool> isAllFilesAccessGranted() async {
    try {
      return await _channel.invokeMethod<bool>('isAllFilesAccessGranted') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openAllFilesSettings() async {
    try {
      await _channel.invokeMethod('openAllFilesSettings');
    } catch (_) {}
  }

  static Future<void> startLiveForegroundService() async {
    try {
      await _channel.invokeMethod('startLiveForeground');
    } catch (_) {}
  }

  static Future<void> stopLiveForegroundService() async {
    try {
      await _channel.invokeMethod('stopLiveForeground');
    } catch (_) {}
  }

  /// True when the app was opened by the assistant service (long-press
  /// home / assistant gesture). Consumed once per launch.
  static Future<bool> consumeAssistantLaunch() async {
    try {
      return await _channel.invokeMethod<bool>('consumeAssistantLaunch') ??
          false;
    } catch (_) {
      return false;
    }
  }
}
