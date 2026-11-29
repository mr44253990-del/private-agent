import 'dart:developer' as developer;
import 'package:shared_preferences/shared_preferences.dart';

/// Central logging helper with privacy built in (Phase 1 / P1-2).
///
/// Rules:
/// - Never log full request bodies, API responses, screen dumps, contact
///   details, or message text.
/// - Log only: host, status code, step number, action name, and content
///   truncated to <=120 chars.
/// - Verbose (debug) logging is behind the `debug_logging` setting,
///   default OFF.
class AppLog {
  static bool _verbose = false;
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    _verbose = prefs.getBool('debug_logging') ?? false;
    _loaded = true;
  }

  static Future<void> setVerbose(bool value) async {
    _verbose = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('debug_logging', value);
  }

  static bool get verbose => _verbose;

  /// Short, safe log line. [detail] is truncated to 120 chars.
  static void info(String tag, String message, [String? detail]) {
    final d = detail == null ? '' : ' | ${_truncate(detail)}';
    developer.log('$message$d', name: tag);
  }

  /// Only emitted when verbose logging is enabled in Settings.
  static void debug(String tag, String message, [String? detail]) {
    if (!_verbose) return;
    info(tag, message, detail);
  }

  static String _truncate(String s, [int max = 120]) =>
      s.length <= max ? s : '${s.substring(0, max)}…';
}

/// Truncate helper for anywhere a short preview is needed.
String truncateForLog(String s, [int max = 120]) =>
    s.length <= max ? s : '${s.substring(0, max)}…';
