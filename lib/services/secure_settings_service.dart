import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Secure storage for secrets (API keys, bot tokens).
///
/// Phase 1 / P1-1: secrets used to live in plaintext SharedPreferences.
/// They now live in Android EncryptedSharedPreferences via
/// flutter_secure_storage. On first run after upgrade, any legacy plaintext
/// value is migrated into secure storage and the old key is deleted.
class SecureSettingsService {
  // Default Android storage for flutter_secure_storage is
  // EncryptedSharedPreferences; no options needed.
  static const _storage = FlutterSecureStorage();

  static const String apiKeyKey = 'api_key';
  static const String telegramBotTokenKey = 'telegram_bot_token';
  static const String groqApiKeyKey = 'groq_api_key';
  static const String deepgramApiKeyKey = 'deepgram_api_key';
  static const String assemblyAiApiKeyKey = 'assemblyai_api_key';
  static const String elevenLabsApiKeyKey = 'elevenlabs_api_key';
  static const String cartesiaApiKeyKey = 'cartesia_api_key';
  // Phase 2 — live voice provider keys (never in plain text, never in git).
  static const String googleLiveApiKeyKey = 'google_live_api_key';
  static const String openAiApiKeyKey = 'openai_api_key';
  static const String elevenLabsAgentIdKey = 'elevenlabs_agent_id';

  /// All keys that must never be stored in plaintext SharedPreferences.
  static const List<String> secretKeys = [
    apiKeyKey,
    telegramBotTokenKey,
    groqApiKeyKey,
    deepgramApiKeyKey,
    assemblyAiApiKeyKey,
    elevenLabsApiKeyKey,
    cartesiaApiKeyKey,
    googleLiveApiKeyKey,
    openAiApiKeyKey,
    elevenLabsAgentIdKey,
  ];

  /// Reads never throw: if secure storage is unavailable (or a test
  /// has no platform channel), a missing key is reported as null —
  /// callers treat that as "not configured", never as a crash.
  static Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {}
  }

  static Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
  }

  /// Migrate legacy plaintext secrets out of SharedPreferences once.
  /// Returns the number of keys migrated.
  static Future<int> migrateLegacySecrets() async {
    final prefs = await SharedPreferences.getInstance();
    var migrated = 0;
    for (final key in secretKeys) {
      final legacy = prefs.getString(key);
      if (legacy == null || legacy.isEmpty) continue;
      final existing = await _storage.read(key: key);
      if (existing == null || existing.isEmpty) {
        await _storage.write(key: key, value: legacy);
      }
      await prefs.remove(key);
      migrated++;
    }
    return migrated;
  }
}
