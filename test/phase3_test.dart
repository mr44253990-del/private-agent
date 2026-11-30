import 'package:flutter_test/flutter_test.dart';
import 'package:private_agent/services/live_errors.dart';
import 'package:private_agent/services/live_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 3 — Gemini Live model list (P0)', () {
    test('default model is gemini-3.8-live, never a preview', () async {
      SharedPreferences.setMockInitialValues({});
      final fresh = await LiveSettings.load();
      expect(fresh.provider, LiveProviderId.google);
      expect(fresh.model, 'gemini-3.8-live');
      expect(LiveCatalog.defaultModel(LiveProviderId.google),
          'gemini-3.8-live');
    });

    test('catalog contains the verified 3.8 family + 2.5 fallbacks', () {
      final google = LiveCatalog.models[LiveProviderId.google]!;
      expect(google.first, 'gemini-3.8-live');
      expect(google, contains('gemini-3.8-live-extended-thinking'));
      expect(google, contains('gemini-live-2.5-flash-native-audio'));
      expect(
        google,
        contains('gemini-2.5-flash-native-audio-preview-12-2025'),
      );
      // Legacy preview is still listed (as a fallback) but marked.
      expect(google, contains('gemini-3.1-flash-live-preview'));
      expect(
        LiveCatalog.isLegacyModel(
          LiveProviderId.google,
          'gemini-3.1-flash-live-preview',
        ),
        isTrue,
      );
      expect(
        LiveCatalog.isLegacyModel(
          LiveProviderId.google,
          'gemini-3.8-live',
        ),
        isFalse,
      );
      expect(
        LiveCatalog.modelNote(
          LiveProviderId.google,
          'gemini-3.1-flash-live-preview',
        ),
        contains('Legacy'),
      );
    });

    test('OpenAI + Deepgram ids are the verified ones', () {
      expect(
        LiveCatalog.defaultModel(LiveProviderId.openAi),
        'gpt-realtime-2.1',
      );
      expect(
        LiveCatalog.models[LiveProviderId.deepgram]!.first,
        'gpt-4o-mini',
      );
    });
  });

  group('Phase 3 — stored-model migration', () {
    test('Phase 2 default migrates to gemini-3.8-live on load', () async {
      SharedPreferences.setMockInitialValues({
        'live_model_google': 'gemini-live-2.5-flash-native-audio',
      });
      final loaded = await LiveSettings.load();
      expect(loaded.models[LiveProviderId.google], 'gemini-3.8-live');
    });

    test('invalid AI Studio id migrates to the new default', () async {
      SharedPreferences.setMockInitialValues({
        'live_model_google': 'gemini-2.5-flash-native-audio',
      });
      final loaded = await LiveSettings.load();
      expect(loaded.models[LiveProviderId.google], 'gemini-3.8-live');
    });

    test('unknown stored model migrates to the provider default', () async {
      SharedPreferences.setMockInitialValues({
        'live_model_openAi': 'gpt-realtime-99',
      });
      final loaded = await LiveSettings.load();
      expect(loaded.models[LiveProviderId.openAi], 'gpt-realtime-2.1');
    });

    test('a valid non-default stored model is kept', () async {
      SharedPreferences.setMockInitialValues({
        'live_model_google': 'gemini-3.8-live-extended-thinking',
      });
      final loaded = await LiveSettings.load();
      expect(
        loaded.models[LiveProviderId.google],
        'gemini-3.8-live-extended-thinking',
      );
    });

    test('migration helper is pure and direct', () {
      expect(
        LiveCatalog.migrateStoredModel(
          LiveProviderId.google,
          'gemini-live-2.5-flash-native-audio',
        ),
        'gemini-3.8-live',
      );
      expect(
        LiveCatalog.migrateStoredModel(
          LiveProviderId.google,
          'gemini-3.8-live',
        ),
        'gemini-3.8-live',
      );
    });
  });

  group('Phase 3 — fallback selection', () {
    test('fallbacks after the default are the next verified models',
        () {
      final fallbacks = LiveCatalog.fallbacksAfter(
        LiveProviderId.google,
        'gemini-3.8-live',
      );
      expect(fallbacks.first, 'gemini-3.8-live-extended-thinking');
      expect(fallbacks, isNot(contains('gemini-3.8-live')));
    });

    test('fallbacks after the last model are empty', () {
      expect(
        LiveCatalog.fallbacksAfter(
          LiveProviderId.google,
          'gemini-3.1-flash-live-preview',
        ),
        isEmpty,
      );
    });

    test('fallbacks after an unknown model return the whole catalog',
        () {
      expect(
        LiveCatalog.fallbacksAfter(LiveProviderId.google, 'no-such-model'),
        LiveCatalog.models[LiveProviderId.google],
      );
    });

    test('withModel copies settings with one model replaced', () {
      final base = LiveSettings();
      final copy = base.withModel(
        LiveProviderId.google,
        'gemini-3.8-live-extended-thinking',
      );
      expect(copy.model, 'gemini-3.8-live-extended-thinking');
      expect(base.model, 'gemini-3.8-live'); // original untouched
      expect(copy.provider, base.provider);
    });
  });

  group('Phase 3 — error classification', () {
    test('model-not-found: 404 / MODEL_NOT_FOUND / not found', () {
      expect(
        classifyLiveFailure(Exception('404 Not Found')),
        LiveErrorKind.modelNotFound,
      );
      expect(
        classifyLiveFailure(
          Exception('MODEL_NOT_FOUND: model gemini-x not found'),
        ),
        LiveErrorKind.modelNotFound,
      );
      expect(
        classifyLiveFailure('Gemini Live error: {error: model not found}'),
        LiveErrorKind.modelNotFound,
      );
    });

    test('invalid key: 401 / 403 / API_KEY_INVALID', () {
      expect(
        classifyLiveFailure(Exception('401 Unauthorized')),
        LiveErrorKind.invalidKey,
      );
      expect(
        classifyLiveFailure(Exception('API key not valid')),
        LiveErrorKind.invalidKey,
      );
      expect(
        classifyLiveFailure(Exception('API_KEY_INVALID')),
        LiveErrorKind.invalidKey,
      );
    });

    test('quota: 429 / RESOURCE_EXHAUSTED', () {
      expect(
        classifyLiveFailure(Exception('429 Too Many Requests')),
        LiveErrorKind.quota,
      );
      expect(
        classifyLiveFailure(Exception('RESOURCE_EXHAUSTED quota exceeded')),
        LiveErrorKind.quota,
      );
    });

    test('network: socket / DNS / timeout / handshake', () {
      expect(
        classifyLiveFailure(
          Exception('SocketException: Failed host lookup'),
        ),
        LiveErrorKind.network,
      );
      expect(
        classifyLiveFailure(Exception('Connection timed out')),
        LiveErrorKind.network,
      );
      expect(
        classifyLiveFailure(Exception('WebSocketException: handshake')),
        LiveErrorKind.network,
      );
    });

    test('not configured is detected', () {
      expect(
        classifyLiveFailure(
          Exception('Google Live is not configured — add a key'),
        ),
        LiveErrorKind.notConfigured,
      );
    });

    test('unknown errors stay unknown and are never swallowed', () {
      expect(
        classifyLiveFailure(Exception('something completely new')),
        LiveErrorKind.unknown,
      );
    });

    test('explanations are plain words naming the provider', () {
      final text = liveErrorExplanation(
        LiveErrorKind.invalidKey,
        LiveProviderId.google,
      );
      expect(text.toLowerCase(), contains('key'));
      expect(text.toLowerCase(), contains('gemini live'));
      expect(
        liveErrorExplanation(
          LiveErrorKind.modelNotFound,
          LiveProviderId.google,
        ),
        contains('not found'),
      );
    });
  });

  group('Phase 3 — key-format hints', () {
    test('a mistyped Google key is flagged, a good-looking one is not',
        () {
      expect(
        keyFormatHint(LiveProviderId.google, 'AIzaSyD-abc123456789012345678901234567890'),
        isNull,
      );
      final hint = keyFormatHint(LiveProviderId.google, 'bad-key');
      expect(hint, isNotNull);
      expect(hint!, contains('AIza'));
    });

    test('short OpenAI / Deepgram keys are flagged', () {
      expect(
        keyFormatHint(LiveProviderId.openAi, 'sk-abc'),
        isNotNull,
      );
      expect(
        keyFormatHint(LiveProviderId.deepgram, 'short'),
        isNotNull,
      );
      expect(
        keyFormatHint(LiveProviderId.openAi, null),
        contains('No key'),
      );
    });
  });
}
