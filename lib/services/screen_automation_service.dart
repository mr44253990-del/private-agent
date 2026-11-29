import 'package:flutter/services.dart';
import 'dart:async';
import 'app_log.dart';

/// Dart bridge to the native AccessibilityService.
/// Provides screen reading, UI element interaction, and gesture control.
class ScreenAutomationService {
  static const _channel = MethodChannel('com.privateagent/accessibility');
  static const _channelTimeout = Duration(seconds: 3);

  static Future<T?> _invoke<T>(String method, [Map<String, Object?>? arguments]) {
    return _channel
        .invokeMethod<T>(method, arguments)
        .timeout(_channelTimeout, onTimeout: () {
      throw TimeoutException(
        'Accessibility channel did not reply to $method within '
        '${_channelTimeout.inSeconds}s',
      );
    });
  }

  /// Verifies that this Flutter engine owns a responsive native channel.
  Future<bool> waitUntilReady() async {
    try {
      return await _invoke<bool>('ping') ?? false;
    } catch (e) {
      AppLog.info('ScreenAutomation', 'Accessibility channel not ready');
      return false;
    }
  }

  /// Log a message to Android's native Log system
  static Future<void> logToNative(String message) async {
    try {
      await _invoke<bool>('logToNative', {'message': message});
    } catch (_) {}
  }

  /// Check if the accessibility service is running
  Future<bool> isServiceRunning() async {
    await logToNative("[ScreenAutomationService] isServiceRunning() CALLED");
    try {
      await logToNative("[ScreenAutomationService] invoking method isServiceRunning...");
      final result = await _invoke<bool>('isServiceRunning') ?? false;
      await logToNative("[ScreenAutomationService] isServiceRunning result = $result");
      return result;
    } catch (e) {
      await logToNative("[ScreenAutomationService] isServiceRunning ERROR = $e");
      return false;
    }
  }

  /// Open Android accessibility settings so user can enable the service
  Future<void> openAccessibilitySettings() async {
    await _channel.invokeMethod('openAccessibilitySettings');
  }

  /// Dump the current screen — returns a list of UI elements
  /// Each element has: text, contentDescription, className, isClickable,
  /// isEditable, isScrollable, bounds, index, depth
  Future<List<Map<String, dynamic>>> dumpScreen() async {
    try {
      final result = await _channel.invokeMethod<List>('dumpScreen');
      if (result == null) return [];
      return result.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (e) {
      return [];
    }
  }

  /// Get a simplified text description of the current screen for the LLM
  Future<String> getScreenDescription() async {
    final nodes = await dumpScreen();
    if (nodes.isEmpty) {
      return 'Could not read screen. Make sure accessibility service is enabled.';
    }

    final buffer = StringBuffer();
    final pkg = await getCurrentPackage();
    if (pkg != null) {
      buffer.writeln('Current app: $pkg');
    }
    buffer.writeln('Screen elements:');

    int count = 0;
    // Limit removed as requested by user. Kotlin now filters invisibles, so this is safe.

    for (final node in nodes) {
      final index = node['index'];
      final text = node['text'] ?? '';
      final desc = node['contentDescription'] ?? '';
      final className = node['className'] ?? '';
      final isClickable = node['isClickable'] == true;
      final isEditable = node['isEditable'] == true;
      final isScrollable = node['isScrollable'] == true;

      String displayText = text.isNotEmpty ? text : desc;
      // P0-2 defence-in-depth: native code already redacts password fields;
      // redact again here in case a dump came from another path.
      displayText = redactSensitiveText(displayText, node);
      if (displayText.isEmpty && !isClickable && !isEditable && !isScrollable) {
        continue; // Skip empty non-interactive nodes
      }

      // Truncate very long text to save tokens
      if (displayText.length > 200) {
        displayText = '${displayText.substring(0, 200)}...';
      }

      final tags = <String>[];
      if (isClickable) tags.add('clickable');
      if (isEditable) tags.add('editable');
      if (isScrollable) tags.add('scrollable');

      final label = displayText.isNotEmpty ? '"$displayText"' : '(no text)';
      final type = className.isNotEmpty ? '[$className]' : '';
      final tagStr = tags.isNotEmpty ? '{${tags.join(", ")}}' : '';
      
      String boundsStr = '';
      if (node['bounds'] != null) {
        final b = node['bounds'];
        final centerX = (b['left'] + b['right']) / 2;
        final centerY = (b['top'] + b['bottom']) / 2;
        boundsStr = ' bounds:[${b['left']},${b['top']},${b['right']},${b['bottom']}] center:(${centerX.round()},${centerY.round()})';
      }

      buffer.writeln('  [$index] $type $label $tagStr$boundsStr');
      count++;
    }

    return buffer.toString();
  }

  /// Get a highly compressed text description of the screen for the LLM
  Future<String> getCompressedScreenDescription(String task) async {
    final nodes = await dumpScreen();
    if (nodes.isEmpty) {
      return 'Could not read screen. Make sure accessibility service is enabled.';
    }

    final buffer = StringBuffer();
    final pkg = await getCurrentPackage();
    if (pkg != null) {
      buffer.writeln('APP: $pkg');
    }
    
    // Extract task keywords for highlighting
    final stopWords = {'to', 'and', 'the', 'a', 'in', 'of', 'for', 'on', 'with', 'at', 'by', 'from', 'go', 'turn', 'open'};
    final keywords = task.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), '').split(RegExp(r'\s+')).where((w) => w.isNotEmpty && !stopWords.contains(w)).toList();

    for (final node in nodes) {
      final index = node['index'];
      final text = node['text'] ?? '';
      final desc = node['contentDescription'] ?? '';
      final className = node['className'] ?? '';
      final isClickable = node['isClickable'] == true;
      final isEditable = node['isEditable'] == true;
      final isScrollable = node['isScrollable'] == true;

      String displayText = text.isNotEmpty ? text : desc;
      displayText = redactSensitiveText(displayText, node);
      final lowerText = displayText.toLowerCase();
      
      // Skip status bar items and internal controls
      if (lowerText.contains('battery') || 
          lowerText.contains('percent') ||
          lowerText.contains('do not disturb') ||
          lowerText.contains('three bars') ||
          lowerText == '🛑 stop macro' ||
          lowerText == 'stop macro' ||
          RegExp(r'^\d{1,2}:\d{2}$').hasMatch(lowerText)) { // time
        continue;
      }

      if (displayText.isEmpty && !isClickable && !isEditable && !isScrollable) {
        continue; // Skip empty non-interactive nodes
      }

      // Truncate very long text to save tokens
      if (displayText.length > 50) {
        displayText = '${displayText.substring(0, 50)}...';
      }

      final tags = <String>[];
      if (isClickable) tags.add('tap');
      if (isEditable) tags.add('edit');
      if (isScrollable) tags.add('scroll');

      // Simplify type
      String type = className.split('.').last;
      if (type == 'TextView') type = 'text';
      else if (type == 'Button') type = 'btn';
      else if (type == 'Switch') type = 'toggle';
      else if (type == 'ImageView') type = 'img';
      else if (type == 'EditText') type = 'input';
      else if (type == 'FrameLayout' || type == 'LinearLayout') type = 'view';
      else type = type.toLowerCase();

      final label = displayText.isNotEmpty ? '"$displayText"' : '';
      final tagStr = tags.isNotEmpty ? '[${tags.join(",")}]' : '';
      
      // Highlight if matches task
      bool isTarget = false;
      if (displayText.isNotEmpty) {
        for (var kw in keywords) {
          if (lowerText.contains(kw)) {
            isTarget = true;
            break;
          }
        }
      }
      
      final targetMark = isTarget ? '*' : '';

      String boundsStr = '';
      if (node['bounds'] != null) {
        final b = node['bounds'];
        final centerX = (b['left'] + b['right']) / 2;
        final centerY = (b['top'] + b['bottom']) / 2;
        boundsStr = ' center:(${centerX.round()},${centerY.round()})';
      }

      buffer.writeln('[$index]$targetMark $type $label $tagStr$boundsStr'.trim().replaceAll(RegExp(r'\s+'), ' '));
    }

    final screenString = buffer.toString();
    AppLog.debug('ScreenAutomation', 'Screen dump extracted', '${nodes.length} nodes');
    return screenString;
  }

  /// Click an element by its visible text
  Future<bool> clickByText(String text) async {
    try {
      return await _channel.invokeMethod<bool>('clickByText', {'text': text}) ??
          false;
    } catch (e) {
      return false;
    }
  }

  /// Click at specific screen coordinates
  Future<bool> clickAt(double x, double y) async {
    try {
      return await _channel
              .invokeMethod<bool>('clickAt', {'x': x, 'y': y}) ??
          false;
    } catch (e) {
      return false;
    }
  }

  /// Type text into an editable field
  Future<bool> typeText(String text, {String? fieldHint}) async {
    try {
      return await _channel.invokeMethod<bool>(
              'typeText', {'text': text, 'fieldHint': fieldHint}) ??
          false;
    } catch (e) {
      return false;
    }
  }

  /// Press the Enter/Search key on the keyboard
  Future<bool> pressEnter() async {
    try {
      return await _channel.invokeMethod<bool>('pressEnter') ?? false;
    } catch (e) {
      return false;
    }
  }

  /// Scroll in a direction ("down", "up")
  Future<bool> scroll(String direction, {String? target}) async {
    try {
      return await _channel.invokeMethod<bool>(
              'scroll', {'direction': direction, 'target': target}) ??
          false;
    } catch (e) {
      return false;
    }
  }

  /// Swipe from one point to another
  Future<bool> swipe(
      double startX, double startY, double endX, double endY) async {
    try {
      return await _channel.invokeMethod<bool>('swipe', {
            'startX': startX,
            'startY': startY,
            'endX': endX,
            'endY': endY,
          }) ??
          false;
    } catch (e) {
      return false;
    }
  }

  /// Press the back button
  Future<bool> pressBack() async {
    try {
      return await _channel.invokeMethod<bool>('pressBack') ?? false;
    } catch (e) {
      return false;
    }
  }

  /// Press the home button
  Future<bool> pressHome() async {
    try {
      return await _channel.invokeMethod<bool>('pressHome') ?? false;
    } catch (e) {
      return false;
    }
  }

  /// Show a native Android Toast message
  Future<void> showToast(String message) async {
    try {
      await _channel.invokeMethod('showToast', {'message': message});
    } catch (e) {
      // ignore
    }
  }

  /// Open notifications panel
  Future<bool> openNotifications() async {
    try {
      return await _channel.invokeMethod<bool>('openNotifications') ?? false;
    } catch (e) {
      return false;
    }
  }

  /// Get current foreground app package name
  Future<String?> getCurrentPackage() async {
    try {
      return await _channel.invokeMethod<String>('getCurrentPackage');
    } catch (e) {
      return null;
    }
  }

  /// Redact text that looks like a password/PIN/OTP field value.
  /// Native code already replaces password-field text with bullets; this
  /// is defence-in-depth for dumps arriving from any other path.
  static String redactSensitiveText(String text, Map<String, dynamic> node) {
    if (text == '••••••') return text;
    final className = (node['className'] as String? ?? '').toLowerCase();
    final viewId = (node['viewId'] as String? ?? '').toLowerCase();
    final isPasswordLike =
        className.contains('edittext') &&
        (viewId.contains('password') ||
            viewId.contains('pin') ||
            viewId.contains('otp') ||
            text.length >= 4 && RegExp(r'^\d{4,8}$').hasMatch(text) && node['isEditable'] == true);
    if (isPasswordLike) return '••••••';
    return text;
  }

  /// Click an element using text + bounds + coordinates, in that order
  /// (Phase 1 §9.3): (1) exact text at the given coordinates, (2) text
  /// anywhere, (3) coordinates only with a bounds sanity check.
  /// Returns which path was used, or null when nothing matched.
  Future<String?> clickElement({
    String? text,
    double? x,
    double? y,
    List<int>? bounds,
  }) async {
    if (text != null && text.isNotEmpty && x != null && y != null) {
      final hit = await findNodeAt(x, y);
      final hitText = (hit?['text'] as String? ?? '').trim();
      if (hitText.isNotEmpty &&
          hitText.toLowerCase().contains(text.toLowerCase())) {
        if (await clickAt(x, y)) return 'text+coords';
      }
    }
    if (text != null && text.isNotEmpty) {
      if (await clickByText(text)) return 'text';
    }
    if (x != null && y != null) {
      if (x < 0 || y < 0 || x > 10000 || y > 10000) return null;
      if (await clickAt(x, y)) return 'coords';
    }
    return null;
  }

  /// What node is actually at (x, y)? Used to verify a tap.
  Future<Map<String, dynamic>?> findNodeAt(double x, double y) async {
    try {
      final result = await _channel.invokeMethod<Map>(
        'findNodeAt',
        {'x': x, 'y': y},
      );
      if (result == null) return null;
      return Map<String, dynamic>.from(result);
    } catch (_) {
      return null;
    }
  }

  /// Verify the screen changed after an action: package changed, or the
  /// target text disappeared / a new expected element appeared.
  /// Returns true when the change is visible.
  Future<bool> verifyScreenChanged({
    required String beforeFingerprint,
    required String task,
    String? targetText,
    String? expectedText,
  }) async {
    await Future.delayed(const Duration(milliseconds: 600));
    final after = await getCompressedScreenDescription(task);
    if (after != beforeFingerprint) {
      if (targetText != null && after.contains(targetText)) return false;
      if (expectedText != null && !after.contains(expectedText)) return false;
      return true;
    }
    return false;
  }
}
