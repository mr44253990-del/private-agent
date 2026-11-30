import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_agent/models/agent_action.dart';
import 'package:private_agent/services/action_handler.dart';
import 'package:private_agent/services/ai_service.dart';
import 'package:private_agent/services/browser_service.dart';
import 'package:private_agent/services/chat_memory.dart';
import 'package:private_agent/services/live_session.dart';
import 'package:private_agent/services/live_settings.dart';
import 'package:private_agent/services/live_voice_controller.dart';
import 'package:private_agent/services/voice_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 2 — voice persistence (P0)', () {
    test('voice choice survives save -> restart -> read', () async {
      SharedPreferences.setMockInitialValues({});
      // User picks a voice in Settings and saves.
      final saved = VoiceSettings(
        handsFree: true,
        ttsEngine: TtsEngineId.system,
        systemTtsVoiceName: 'en-GB-TestVoice',
        elevenLabsVoiceId: 'my-elevenlabs-voice',
        cartesiaVoiceId: 'my-cartesia-voice',
        ttsRate: 0.75,
        ttsPitch: 1.2,
        language: 'bn',
      );
      await saved.save();

      // Simulate an app restart: load a fresh instance from storage.
      final reloaded = await VoiceSettings.load();
      expect(reloaded.systemTtsVoiceName, 'en-GB-TestVoice');
      expect(reloaded.elevenLabsVoiceId, 'my-elevenlabs-voice');
      expect(reloaded.cartesiaVoiceId, 'my-cartesia-voice');
      expect(reloaded.ttsRate, 0.75);
      expect(reloaded.ttsPitch, 1.2);
      expect(reloaded.language, 'bn');
      expect(reloaded.ttsEngine, TtsEngineId.system);
    });

    test('a second save overwrites the first (no stale voice)', () async {
      SharedPreferences.setMockInitialValues({});
      final first = VoiceSettings(systemTtsVoiceName: 'Voice-A');
      await first.save();
      final second = VoiceSettings(systemTtsVoiceName: 'Voice-B');
      await second.save();
      final reloaded = await VoiceSettings.load();
      expect(reloaded.systemTtsVoiceName, 'Voice-B');
    });

    test('defaults apply when nothing was ever saved', () async {
      SharedPreferences.setMockInitialValues({});
      final fresh = await VoiceSettings.load();
      expect(fresh.systemTtsVoiceName, '');
      expect(
        fresh.elevenLabsVoiceId,
        '21m00Tcm4TlvDq8ikWAM',
      );
      expect(fresh.handsFree, isTrue);
    });
  });

  group('Phase 2 — live settings', () {
    test('provider/model/voice/relay/system-prompt round-trip', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = LiveSettings(
        provider: LiveProviderId.openAi,
        relayMode: true,
        systemPrompt: 'Behave like a pirate.',
        useCustomSystemPrompt: true,
      );
      settings.models[LiveProviderId.openAi] = 'gpt-realtime-2.1-mini';
      settings.voices[LiveProviderId.openAi] = 'coral';
      await settings.save();

      final reloaded = await LiveSettings.load();
      expect(reloaded.provider, LiveProviderId.openAi);
      expect(reloaded.model, 'gpt-realtime-2.1-mini');
      expect(reloaded.voice, 'coral');
      expect(reloaded.relayMode, isTrue);
      expect(
        reloaded.effectiveSystemPrompt,
        'Behave like a pirate.',
      );
    });

    test('relay mode is OFF by default and default prompt is used', () async {
      SharedPreferences.setMockInitialValues({});
      final fresh = await LiveSettings.load();
      expect(fresh.relayMode, isFalse);
      expect(fresh.provider, LiveProviderId.google);
      expect(
        fresh.effectiveSystemPrompt,
        contains('Rakib Assistant'),
      );
      // GA default model only — never a preview model.
      // Phase 3: default is gemini-3.8-live (GA 2026-09-15).
      expect(fresh.model, 'gemini-3.8-live');
    });

    test('unconfigured provider reports not-configured, never fake', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await LiveSettings.load();
      // No keys in the mock secure storage, so this must say so.
      final status = await settings.configurationStatus();
      expect(status.toLowerCase(), contains('not configured'));
      expect(await settings.isConfigured, isFalse);
    });
  });

  group('Phase 2 — action parsing + honesty', () {
    test('parseAction extracts JSON embedded in prose', () {
      final ai = AiService();
      final action = ai.parseAction(
        'Sure — opening YouTube now: '
        '{"action": "open_app", "params": {"app_name": "YouTube"}, '
        '"response": "Opening YouTube."} Let me know if you need more.',
      );
      expect(action, isNotNull);
      expect(action!.action, 'open_app');
      expect(action.params['app_name'], 'YouTube');
    });

    test('parseAction still accepts pure JSON and code fences', () {
      final ai = AiService();
      expect(
        ai.parseAction(
          '{"action": "set_volume", "params": {"level": 80}, "response": "OK"}',
        )?.action,
        'set_volume',
      );
      expect(
        ai.parseAction(
          '```json\n{"action": "press_back", "params": {}, "response": "Back."}\n```',
        )?.action,
        'press_back',
      );
      expect(ai.parseAction('Hello, how are you?'), isNull);
    });

    test('unknown actions fail loudly instead of pretending success', () async {
      final handler = ActionHandler();
      final result = await handler.execute(
        AgentAction(
          action: 'fly_to_the_moon',
          params: {},
          response: 'On my way to the moon!',
        ),
      );
      expect(result.success, isFalse);
      expect(result.details, contains('Unknown action'));
    });
  });

  group('Phase 2 — browser tabs persist', () {
    test('tabs survive save -> reload', () async {
      SharedPreferences.setMockInitialValues({});
      final browser = BrowserService.instance;
      await browser.load();
      await browser.openUrl('https://www.google.com');
      await browser.newTab('https://example.com');
      await browser.selectTab(1);
      expect(browser.tabCount, 2);

      // Simulate restart: fresh load from the same prefs.
      final reloaded = BrowserService.instance;
      await reloaded.load();
      expect(reloaded.tabCount, 2);
      expect(reloaded.activeIndex, 1);
      expect(reloaded.activeTab?.url, 'https://example.com');
      await reloaded.setAgentActive(false);
    });

    test('takeover stops the agent', () async {
      SharedPreferences.setMockInitialValues({});
      final browser = BrowserService.instance;
      await browser.load();
      await browser.openUrl('https://www.google.com', asAgent: true);
      expect(browser.agentActive, isTrue);
      await browser.requestTakeover();
      expect(browser.agentActive, isFalse);
      expect(browser.takeoverRequested, isTrue);
    });
  });

  group('Phase 2 — chat memory', () {
    setUpAll(() {
      // path_provider has no test implementation; point documents at one
      // fixed tmp dir (same path on every call, or facts would vanish).
      final dir = Directory.systemTemp.createTempSync('rakib_phase2_test_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async {
              if (call.method == 'getApplicationDocumentsDirectory') {
                return dir.path;
              }
              return null;
            },
          );
    });

    test('remember + retrieve returns only relevant facts', () async {
      expect(ChatMemory.isRememberRequest('মনে রাখো আমার বার্থডে ৫ জানুয়ারি'), isTrue);
      expect(ChatMemory.isRememberRequest('remember that I like tea'), isTrue);
      expect(ChatMemory.isRememberRequest('open youtube'), isFalse);

      await ChatMemory.instance.remember(
        'মনে রাখো my birthday is 5 January',
        chatId: 'test-chat',
      );
      await ChatMemory.instance.remember(
        'remember that I like green tea',
        chatId: 'test-chat',
      );
      final hits = await ChatMemory.instance.retrieveRelevant(
        'when is my birthday?',
        chatId: 'test-chat',
      );
      expect(hits, isNotEmpty);
      expect(hits.first.toLowerCase(), contains('birthday'));
      // Unrelated query gets no facts — no token bloat.
      final misses = await ChatMemory.instance.retrieveRelevant(
        'quantum entanglement zzzqqq',
        chatId: 'test-chat',
      );
      expect(misses, isEmpty);
    });
  });

  group('Phase 2 — PCM helpers', () {
    test('pcmToWav wraps PCM in a valid 44-byte WAV header', () {
      final pcm = Uint8List.fromList(List<int>.filled(320, 0));
      final wav = pcmToWav(pcm, 24000);
      expect(wav.length, 44 + 320);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      final rate = ByteData.sublistView(wav, 24, 28).getUint32(0, Endian.little);
      expect(rate, 24000);
    });

    test('16k -> 24k resample keeps 3:2 sample ratio', () {
      final input = Uint8List(320); // 160 samples
      final out = resample16kTo24k(input);
      expect(out.lengthInBytes, 480); // 240 samples
    });
  });
}
