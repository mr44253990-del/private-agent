import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'action_handler.dart';
import 'ai_service.dart';
import 'app_log.dart';
import 'secure_settings_service.dart';

/// Telegram bot (Phase 1 item (i), hardened per audit §7).
///
/// - P0-1 allowlist: `telegram_allowed_chat_id` (comma list). Default empty
///   = the bot refuses EVERYONE until the owner sets it. `/start` from any
///   chat replies with that chat's id so the owner can paste it into
///   Settings — nothing is ever executed for a non-allowlisted chat.
/// - P0-3: contact PII is never forwarded to Telegram by default. Full
///   details only for the allowlisted owner AND when
///   `telegram_share_contact_details` is ON (default OFF).
/// - P1-3: `_lastUpdateId` persisted after every update; restart never
///   re-runs a command. Messages older than 60 s are ignored on startup.
/// - P1-4: dangerous actions (`run_adb_command`, `make_call`, `send_sms`)
///   from Telegram need an explicit "YES" reply, unless the owner enables
///   `telegram_trusted_mode` (default OFF, with a warning in Settings).
/// - Backoff: 1 s → 2 s → 4 s → 8 s → 16 s → 30 s cap, reset on success.
///   401 stops polling (bad token, notify in-app); 409 backs off.
/// - Foreground service: while polling, a persistent notification keeps
///   the listener alive when the app is killed (native TelegramPollService).
/// - One command at a time per chat; a second message is queued with a
///   "still working" reply.
/// - Commands: /start /help /status /cancel /voice <on|off>.
class TelegramService {
  static const _telegramChannel = MethodChannel('com.privateagent/telegram');

  final ActionHandler _actionHandler;
  final AiService _aiService;

  String _botToken = '';
  bool _isEnabled = false;
  List<String> _allowedChatIds = [];
  bool _shareContactDetails = false;
  bool _trustedMode = false;
  int _lastUpdateId = 0;
  bool _isPolling = false;
  Timer? _pollingTimer;
  int _backoffSeconds = 1;
  bool _busy = false;
  String? _pendingConfirmation;
  String? _pendingConfirmationChatId;
  bool _tokenInvalid = false;

  /// Called when polling stops because the token is invalid.
  void Function()? onTokenInvalid;

  /// Called when a command needs the app (e.g. /voice toggle).
  void Function(bool handsFree)? onVoiceToggle;

  /// Cancel the currently running task (wired by HomeScreen).
  void Function()? onCancelTask;

  TelegramService(this._actionHandler, this._aiService);

  String get botToken => _botToken;
  bool get isEnabled => _isEnabled;
  bool get tokenInvalid => _tokenInvalid;
  List<String> get allowedChatIds => List.unmodifiable(_allowedChatIds);

  Future<void> init() async {
    await SecureSettingsService.migrateLegacySecrets();
    _botToken =
        await SecureSettingsService.read(
          SecureSettingsService.telegramBotTokenKey,
        ) ??
        '';
    final prefs = await SharedPreferences.getInstance();
    _isEnabled = prefs.getBool('telegram_enabled') ?? false;
    _lastUpdateId = prefs.getInt('telegram_last_update_id') ?? 0;
    _allowedChatIds = _parseAllowlist(
      prefs.getString('telegram_allowed_chat_id') ?? '',
    );
    _shareContactDetails =
        prefs.getBool('telegram_share_contact_details') ?? false;
    _trustedMode = prefs.getBool('telegram_trusted_mode') ?? false;

    if (_isEnabled && _botToken.isNotEmpty) {
      startPolling();
    }
  }

  static List<String> _parseAllowlist(String raw) => raw
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  bool isAllowed(String chatId) =>
      _allowedChatIds.isNotEmpty && _allowedChatIds.contains(chatId);

  Future<void> saveSettings({
    required String botToken,
    required bool isEnabled,
    String? allowedChatId,
    bool? shareContactDetails,
    bool? trustedMode,
  }) async {
    _botToken = botToken;
    _isEnabled = isEnabled;
    if (allowedChatId != null) {
      _allowedChatIds = _parseAllowlist(allowedChatId);
    }
    if (shareContactDetails != null) _shareContactDetails = shareContactDetails;
    if (trustedMode != null) _trustedMode = trustedMode;
    final prefs = await SharedPreferences.getInstance();
    await SecureSettingsService.write(
      SecureSettingsService.telegramBotTokenKey,
      _botToken,
    );
    await prefs.setBool('telegram_enabled', _isEnabled);
    await prefs.setString(
      'telegram_allowed_chat_id',
      _allowedChatIds.join(','),
    );
    await prefs.setBool(
      'telegram_share_contact_details',
      _shareContactDetails,
    );
    await prefs.setBool('telegram_trusted_mode', _trustedMode);

    if (_isEnabled && _botToken.isNotEmpty) {
      _tokenInvalid = false;
      startPolling();
    } else {
      stopPolling();
    }
  }

  Future<void> _persistLastUpdateId() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('telegram_last_update_id', _lastUpdateId);
  }

  void startPolling() {
    if (_isPolling) return;
    _isPolling = true;
    _backoffSeconds = 1;
    _startForeground();
    _pollUpdates();
  }

  void stopPolling() {
    _isPolling = false;
    _pollingTimer?.cancel();
    _stopForeground();
  }

  Future<void> _startForeground() async {
    try {
      await _telegramChannel.invokeMethod('startTelegramForeground');
    } catch (_) {}
  }

  Future<void> _stopForeground() async {
    try {
      await _telegramChannel.invokeMethod('stopTelegramForeground');
    } catch (_) {}
  }

  Future<void> _pollUpdates() async {
    if (!_isPolling || _botToken.isEmpty) return;

    try {
      final url = Uri.parse('https://api.telegram.org/bot$_botToken/getUpdates');
      final response = await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'offset': _lastUpdateId + 1,
              'timeout': 30,
              'allowed_updates': ['message'],
            }),
          )
          .timeout(const Duration(seconds: 35));

      if (response.statusCode == 200) {
        _backoffSeconds = 1;
        final data = jsonDecode(response.body);
        if (data['ok'] == true) {
          final results = data['result'] as List;
          for (final update in results) {
            _lastUpdateId = update['update_id'] as int;
            await _persistLastUpdateId();
            final message = update['message'];
            if (message == null) continue;
            final date = message['date'] as int? ?? 0;
            // Ignore stale messages (>60 s old) on startup — replay guard.
            if (DateTime.now().millisecondsSinceEpoch ~/ 1000 - date > 60) {
              continue;
            }
            final text = message['text'] as String?;
            final chatId = message['chat']?['id']?.toString();
            if (text == null || chatId == null) continue;
            unawaited(_handleIncomingMessage(chatId, text));
          }
        }
      } else if (response.statusCode == 401) {
        // Bad token — stop polling, do not retry. Tell the app.
        AppLog.info('Telegram', 'Polling stopped: invalid bot token (401)');
        _tokenInvalid = true;
        stopPolling();
        onTokenInvalid?.call();
        return;
      } else if (response.statusCode == 409) {
        AppLog.info('Telegram', 'getUpdates conflict (409) — backing off');
        _backoffSeconds = (_backoffSeconds * 2).clamp(1, 30);
      } else {
        _backoffSeconds = (_backoffSeconds * 2).clamp(1, 30);
      }
    } catch (e) {
      AppLog.info('Telegram', 'Polling error, backing off');
      _backoffSeconds = (_backoffSeconds * 2).clamp(1, 30);
    }

    if (_isPolling) {
      _pollingTimer = Timer(
        Duration(seconds: _backoffSeconds),
        _pollUpdates,
      );
    }
  }

  static const String _helpText =
      'Rakib Assistant — commands:\n'
      '/start — show your chat id + help\n'
      '/help — this list\n'
      '/status — accessibility, overlay, model, hands-free\n'
      '/cancel — cancel the running task\n'
      '/voice on|off — hands-free voice\n'
      'Anything else is treated as a request to the assistant.';

  Future<void> _handleIncomingMessage(String chatId, String text) async {
    // /start always answers with the chat id (owner setup helper) — but
    // executes nothing.
    if (text.trim() == '/start') {
      await _sendMessage(
        chatId,
        'Hello, I am Rakib Assistant.\nYour chat id is: $chatId\n'
        'Paste it into Settings > Telegram > Allowed chat id to enable me.\n\n$_helpText',
      );
      return;
    }

    // P0-1: default-deny allowlist. No execution, no AI call.
    if (!isAllowed(chatId)) {
      AppLog.info('Telegram', 'Blocked message from non-allowlisted chat');
      await _sendMessage(
        chatId,
        'Sorry, this bot is private. Your chat id is $chatId — the owner '
        'must add it to the allowlist in Settings > Telegram.',
      );
      return;
    }

    if (_busy) {
      await _sendMessage(
        chatId,
        'I am still working on your last request — please wait a moment.',
      );
      return;
    }

    final trimmed = text.trim();
    if (trimmed == '/help') {
      await _sendMessage(chatId, _helpText);
      return;
    }
    if (trimmed == '/status') {
      await _sendMessage(chatId, await _statusText());
      return;
    }
    if (trimmed == '/cancel') {
      onCancelTask?.call();
      await _sendMessage(chatId, 'Cancelling the running task.');
      return;
    }
    if (trimmed.startsWith('/voice')) {
      final arg = trimmed.replaceFirst('/voice', '').trim().toLowerCase();
      if (arg == 'on' || arg == 'off') {
        onVoiceToggle?.call(arg == 'on');
        await _sendMessage(chatId, 'Hands-free voice ${arg == 'on' ? 'ON' : 'OFF'}.');
      } else {
        await _sendMessage(chatId, 'Usage: /voice on  or  /voice off');
      }
      return;
    }
    if (trimmed.startsWith('/')) {
      await _sendMessage(chatId, 'Unknown command.\n\n$_helpText');
      return;
    }

    // P1-4: pending confirmation (YES / anything else cancels).
    if (_pendingConfirmation != null &&
        _pendingConfirmationChatId == chatId) {
      final pending = _pendingConfirmation!;
      _pendingConfirmation = null;
      _pendingConfirmationChatId = null;
      if (trimmed.toUpperCase() == 'YES') {
        await _runCommand(chatId, pending);
      } else {
        await _sendMessage(chatId, 'Cancelled — nothing was run.');
      }
      return;
    }

    _busy = true;
    try {
      await _runCommand(chatId, trimmed);
    } finally {
      _busy = false;
    }
  }

  Future<String> _statusText() async {
    final a11y = await _actionHandler.screenAutomation.isServiceRunning();
    return 'Rakib Assistant status:\n'
        '• Accessibility: ${a11y ? 'ON' : 'OFF'}\n'
        '• Model: ${_aiService.model}\n'
        '• Provider: ${_aiService.baseUrl}\n'
        '• Telegram polling: ${_isPolling ? 'ON' : 'OFF'}\n'
        '• Allowlisted chats: ${_allowedChatIds.length}';
  }

  static const _dangerousActions = {'run_adb_command', 'make_call', 'send_sms'};

  Future<void> _runCommand(String chatId, String text) async {
    await _sendMessage(chatId, '🤖 Received. Working on it…');
    try {
      final aiResponse = await _aiService.sendMessage(text);
      final action = _aiService.parseAction(aiResponse);

      if (action != null) {
        // P1-4: dangerous actions need an explicit YES first.
        if (_dangerousActions.contains(action.action) && !_trustedMode) {
          _pendingConfirmation = text;
          _pendingConfirmationChatId = chatId;
          await _sendMessage(
            chatId,
            'This request would run a privileged action (${action.action}).\n'
            'Reply YES to confirm, anything else to cancel.',
          );
          return;
        }
        final result = await _actionHandler.execute(
          action,
          aiService: _aiService,
          onProgress: (msg) {
            _sendMessage(chatId, '⏳ $msg');
          },
        );
        await _sendMessage(chatId, _safeDetails(action.action, result.details));
      } else {
        await _sendMessage(chatId, '💬 $aiResponse');
      }
    } catch (e) {
      await _sendMessage(chatId, '❌ Error: could not complete that request.');
      AppLog.info('Telegram', 'Command failed');
    }
  }

  /// P0-3: never forward contact PII (or any phone/email) to Telegram by
  /// default. Full details only for the owner with the explicit opt-in.
  String _safeDetails(String actionName, String? details) {
    final d = details ?? 'Done';
    if (_shareContactDetails) return '✅ $d';
    if (actionName == 'search_contact') {
      final count = RegExp(r'Found (\d+)').firstMatch(d)?.group(1) ?? '?';
      return '✅ Found $count contact(s). Open the app to see details.';
    }
    final hasPii = RegExp(
      r'(\+?\d[\d\s\-()]{7,}\d|[\w.+-]+@[\w-]+\.[\w.]+)',
    ).hasMatch(d);
    if (hasPii) {
      return '✅ Done. Details contain a phone number or email — open the app to see them.';
    }
    return '✅ $d';
  }

  Future<void> _sendMessage(String chatId, String text) async {
    if (_botToken.isEmpty) return;
    try {
      final url = Uri.parse(
        'https://api.telegram.org/bot$_botToken/sendMessage',
      );
      await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'chat_id': chatId, 'text': text}),
          )
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      AppLog.info('Telegram', 'Failed to send message');
    }
  }

  void dispose() {
    stopPolling();
  }
}
