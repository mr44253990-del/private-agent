import 'package:shared_preferences/shared_preferences.dart';
import 'secure_settings_service.dart';

/// Live-voice provider ids. Only providers verified against current
/// (2026-11-30) docs are offered — see docs/PHASE2_RESEARCH.md.
/// Cartesia is deliberately NOT a live provider: it has no verified
/// single-WebSocket voice-agent API (it stays a TTS provider).
enum LiveProviderId { google, openAi, deepgram, elevenLabs }

extension LiveProviderIdLabel on LiveProviderId {
  String get label => switch (this) {
    LiveProviderId.google => 'Google Gemini Live',
    LiveProviderId.openAi => 'OpenAI Realtime',
    LiveProviderId.deepgram => 'Deepgram Voice Agent',
    LiveProviderId.elevenLabs => 'ElevenLabs Conversational AI',
  };
  String get shortLabel => switch (this) {
    LiveProviderId.google => 'Gemini Live',
    LiveProviderId.openAi => 'OpenAI Realtime',
    LiveProviderId.deepgram => 'Deepgram',
    LiveProviderId.elevenLabs => 'ElevenLabs',
  };
  static LiveProviderId fromId(String? id) => LiveProviderId.values
      .firstWhere((e) => e.name == id, orElse: () => LiveProviderId.google);
}

/// Per-provider model + voice catalogues.
///
/// Phase 3 (2026-11-30) — Gemini Live models re-verified against the
/// official docs at implementation time:
/// - ai.google.dev/gemini-api/docs/models — "gemini-3.8-live" is the
///   "Default Live API model for most low-latency voice agent experiences
///   without reasoning delays", GA since 2026-09-15.
/// - docs.cloud.google.com Gemini 3.8 Live guide — model IDs
///   `gemini-3.8-live` and `gemini-3.8-live-extended-thinking`, GA,
///   audio in 16 kHz PCM, audio out 24 kHz PCM, Live Avatar video output
///   (audio-only by default here), async NON_BLOCKING function calling
///   is the default, VAD / affective dialogue / proactive audio on by
///   default.
/// - OpenAI Realtime `gpt-realtime-2.1` / `gpt-realtime-2.1-mini`
///   re-verified 2026-11-30 (OpenAI community announcement 2026-07-06).
/// - Deepgram Voice Agent `nova-3` (listen) + `aura-2` (speak) +
///   `gpt-4o-mini` (think) re-verified 2026-11-30
///   (developers.deepgram.com voice-agent guides, updated 2026-11-07).
/// - ElevenLabs Conversational AI signed-URL flow was verified in
///   Phase 2 (2026-11-30) and was NOT re-checked in Phase 3 — the
///   endpoint is unchanged in code; treat as verified-Phase-2.
/// Phase 4 (2026-11-30) re-verified against the official docs again:
/// - OpenAI Realtime `gpt-realtime-2.1` / `gpt-realtime-2.1-mini`
///   (developers.openai.com/api/docs/guides/realtime-conversations);
///   GA audio events are response.output_audio.delta (the beta
///   response.audio.delta names are gone — fixed in live_providers).
/// - Deepgram Voice Agent `nova-3` (listen) + `aura-2` (speak) +
///   `gpt-4o-mini` (think), wss://agent.deepgram.com/v1/agent/converse.
/// - ElevenLabs Conversational AI GET get_signed_url + ping/pong +
///   conversation_initiation_metadata ready signal.
/// Defaults are GA (non-preview) models only — never a preview model.
class LiveCatalog {
  static const Map<LiveProviderId, List<String>> models = {
    LiveProviderId.google: [
      // Default first. Order = fallback order used by the connection
      // test and by LiveVoiceController when a model 404s.
      'gemini-3.8-live',
      'gemini-3.8-live-extended-thinking',
      // GA on the AI Studio Developer API. (The Vertex/Enterprise name
      // for the same family is gemini-live-2.5-flash-native-audio; on
      // AI Studio the equivalent preview id is
      // gemini-2.5-flash-native-audio-preview-12-2025 — Phase 2 used
      // the Vertex name as the AI Studio default, which is very likely
      // why the models "no longer exist".)
      'gemini-live-2.5-flash-native-audio',
      'gemini-2.5-flash-native-audio-preview-12-2025',
      // Legacy preview — Google recommends updating to Gemini 3.8 Live.
      'gemini-3.1-flash-live-preview',
    ],
    LiveProviderId.openAi: ['gpt-realtime-2.1', 'gpt-realtime-2.1-mini'],
    // Deepgram's think-model is the LLM Deepgram proxies to (OpenAI
    // compatible). Default is a small fast model; user can type any.
    LiveProviderId.deepgram: ['gpt-4o-mini', 'gpt-4o', 'claude-sonnet-4-5'],
    // ElevenLabs Conversational AI uses an agent_id, not a model id.
    LiveProviderId.elevenLabs: ['conversational-ai'],
  };

  /// Short human label shown next to a model in Settings, e.g. a
  /// legacy warning. Empty string = no note.
  static String modelNote(LiveProviderId provider, String model) {
    if (provider == LiveProviderId.google) {
      if (model == 'gemini-3.1-flash-live-preview') {
        return 'Legacy — Google recommends Gemini 3.8 Live';
      }
      if (model == 'gemini-2.5-flash-native-audio-preview-12-2025') {
        return 'AI Studio preview id';
      }
      if (model == 'gemini-live-2.5-flash-native-audio') {
        return 'GA (AI Studio)';
      }
      if (model == 'gemini-3.8-live-extended-thinking') {
        return 'GA — higher reasoning';
      }
      if (model == 'gemini-3.8-live') return 'GA — default';
    }
    return '';
  }

  static bool isLegacyModel(LiveProviderId provider, String model) =>
      provider == LiveProviderId.google &&
      model == 'gemini-3.1-flash-live-preview';

  /// Ordered fallback models for [provider] after [failedModel]:
  /// the remaining catalog entries, in catalog order.
  static List<String> fallbacksAfter(
    LiveProviderId provider,
    String failedModel,
  ) {
    final list = models[provider]!;
    final idx = list.indexOf(failedModel);
    if (idx < 0) return List<String>.from(list);
    return list.sublist(idx + 1);
  }

  /// Phase 2 stored-model migration (applied on load, then saved):
  /// - 'gemini-2.5-flash-native-audio' was never a valid AI Studio Live
  ///   model id (it is a generateContent id) — it 404s on the Live
  ///   endpoint, so migrate it to the new default.
  /// - 'gemini-live-2.5-flash-native-audio' was the Phase 2 default and
  ///   is still a valid GA id, but the user asked for 3.8 Live as the
  ///   default — migrate stored copies to 'gemini-3.8-live'.
  /// - Anything not in the current catalog migrates to the default.
  static String migrateStoredModel(LiveProviderId provider, String stored) {
    if (provider == LiveProviderId.google) {
      if (stored == 'gemini-2.5-flash-native-audio' ||
          stored == 'gemini-live-2.5-flash-native-audio') {
        return 'gemini-3.8-live';
      }
    }
    if (!models[provider]!.contains(stored)) {
      return defaultModel(provider);
    }
    return stored;
  }

  /// Prebuilt voices per provider.
  static const Map<LiveProviderId, List<String>> voices = {
    LiveProviderId.google: [
      'Puck',
      'Charon',
      'Kore',
      'Fenrir',
      'Aoede',
      'Leda',
      'Orus',
      'Zephyr',
      'Callirrhoe',
      'Autonoe',
      'Enceladus',
      'Iapetus',
      'Umbriel',
      'Algieba',
      'Despina',
      'Erinome',
      'Algenib',
      'Rasalgethi',
      'Laomedeia',
      'Alnilam',
      'Schedar',
      'Gacrux',
      'Pulcherrima',
      'Achird',
      'Zubenelgenubi',
      'Vindemiatrix',
      'Sadachbia',
      'Sadaltager',
      'Sulafat',
    ],
    LiveProviderId.openAi: [
      'alloy',
      'ash',
      'ballad',
      'coral',
      'echo',
      'sage',
      'shimmer',
      'verse',
      'marin',
      'cedar',
    ],
    // Deepgram Aura-2 voices.
    LiveProviderId.deepgram: [
      'aura-2-thalia-en',
      'aura-2-asteria-en',
      'aura-2-luna-en',
      'aura-2-stella-en',
      'aura-2-athena-en',
      'aura-2-hera-en',
      'aura-2-orion-en',
      'aura-2-aries-en',
      'aura-2-arcas-en',
      'aura-2-zeus-en',
      'aura-2-perseus-en',
      'aura-2-apollo-en',
    ],
    // ElevenLabs agent voices are configured on the agent itself;
    // the field is kept so the UI stays uniform.
    LiveProviderId.elevenLabs: ['agent-default'],
  };

  static String defaultModel(LiveProviderId p) => models[p]!.first;
  static String defaultVoice(LiveProviderId p) => voices[p]!.first;
}

/// Live-voice + relay + system-prompt settings. Single source of truth,
/// persisted in SharedPreferences (non-secret) + secure storage (keys).
/// Everything auto-saves; nothing here is ever faked — a provider with
/// no key/model reports "not configured".
class LiveSettings {
  LiveProviderId provider;
  Map<LiveProviderId, String> models;
  Map<LiveProviderId, String> voices;
  bool relayMode; // Live-to-Text relay (OFF by default).
  String systemPrompt; // '' = built-in default.
  bool useCustomSystemPrompt;
  // Phase 5: Always-on Live — the live session stays connected (voice
  // on) even when the app is backed/minimised, held alive by a
  // microphone foreground service. ON by default; the Settings toggle
  // turns it OFF -> back to normal mode (live stops on minimise).
  bool alwaysOnLive;
  // Phase 5: auto-connect Live (and turn voice on) when a provider key
  // is saved / on launch while configured. Set by Settings when a key
  // is saved; Home consumes it on resume.
  bool autoConnectLive;

  LiveSettings({
    this.provider = LiveProviderId.google,
    Map<LiveProviderId, String>? models,
    Map<LiveProviderId, String>? voices,
    this.relayMode = false,
    this.systemPrompt = '',
    this.useCustomSystemPrompt = false,
    this.alwaysOnLive = true,
    this.autoConnectLive = true,
  })  : models = models ??
            {for (final p in LiveProviderId.values) p: LiveCatalog.defaultModel(p)},
        voices = voices ??
            {for (final p in LiveProviderId.values) p: LiveCatalog.defaultVoice(p)};

  String get model => models[provider] ?? LiveCatalog.defaultModel(provider);
  String get voice => voices[provider] ?? LiveCatalog.defaultVoice(provider);

  /// Copy with one provider's model replaced (used by the connection
  /// fallback: retry the same provider with the next verified model).
  LiveSettings withModel(LiveProviderId p, String model) {
    final next = Map<LiveProviderId, String>.from(models)..[p] = model;
    return LiveSettings(
      provider: provider,
      models: next,
      voices: Map<LiveProviderId, String>.from(voices),
      relayMode: relayMode,
      systemPrompt: systemPrompt,
      useCustomSystemPrompt: useCustomSystemPrompt,
      alwaysOnLive: alwaysOnLive,
      autoConnectLive: autoConnectLive,
    );
  }

  static const String defaultSystemPrompt = '''
You are Rakib Assistant, a helpful AI assistant that controls an Android phone for your owner Rakibul. You can perform device actions and also have normal conversations. Be concise, friendly and direct. Reply in the same language the user speaks to you (English or Bengali).

When the user wants a device action, respond with ONLY a JSON object (no markdown, no code fences, no extra text):
{"action": "action_name", "params": {"key": "value"}, "response": "What you say to the user"}

Available actions: open_app {"app_name"}, launch_package {"package_name"}, make_call {"contact_name" | "phone_number"}, send_sms {"contact_name" | "phone_number", "message"}, search_contact {"query"}, set_alarm {"hour","minute","label"}, set_timer {"seconds","label"}, set_volume {"level"}, set_brightness {"level"}, send_email {"to","subject","body"}, open_url {"url"}, open_browser {"url"} (opens a page in the assistant's in-app background browser), read_screen {}, click_element {"text" | "x","y"}, type_on_screen {"text","field_hint"}, scroll_screen {"direction"}, press_back {}, execute_task {"goal"} (anything multi-step: open + search, open + send, etc.).

Rules: multi-step requests MUST use execute_task, never open_app. For normal conversation just reply in plain text. Never claim an action succeeded unless the assistant confirms it. Never invent contacts, apps or results.
''';

  String get effectiveSystemPrompt =>
      (useCustomSystemPrompt && systemPrompt.trim().isNotEmpty)
          ? systemPrompt.trim()
          : defaultSystemPrompt;

  static Future<LiveSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final models = <LiveProviderId, String>{};
    final voices = <LiveProviderId, String>{};
    for (final p in LiveProviderId.values) {
      // Phase 3: migrate any stored Phase 2 model id to the current
      // catalog (old default -> gemini-3.8-live, invalid ids -> default).
      models[p] = LiveCatalog.migrateStoredModel(
        p,
        prefs.getString('live_model_${p.name}') ??
            LiveCatalog.defaultModel(p),
      );
      voices[p] = prefs.getString('live_voice_${p.name}') ??
          LiveCatalog.defaultVoice(p);
    }
    return LiveSettings(
      provider: LiveProviderIdLabel.fromId(prefs.getString('live_provider')),
      models: models,
      voices: voices,
      relayMode: prefs.getBool('live_relay_mode') ?? false,
      systemPrompt: prefs.getString('live_system_prompt') ?? '',
      useCustomSystemPrompt:
          prefs.getBool('live_use_custom_system_prompt') ?? false,
      alwaysOnLive: prefs.getBool('live_always_on') ?? true,
      autoConnectLive: prefs.getBool('live_auto_connect') ?? true,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('live_provider', provider.name);
    for (final p in LiveProviderId.values) {
      await prefs.setString('live_model_${p.name}', models[p]!);
      await prefs.setString('live_voice_${p.name}', voices[p]!);
    }
    await prefs.setBool('live_relay_mode', relayMode);
    await prefs.setString('live_system_prompt', systemPrompt);
    await prefs.setBool('live_use_custom_system_prompt', useCustomSystemPrompt);
    await prefs.setBool('live_always_on', alwaysOnLive);
    await prefs.setBool('live_auto_connect', autoConnectLive);
  }

  /// Secure-storage key for the current provider's credential.
  String get keyName => switch (provider) {
        LiveProviderId.google => SecureSettingsService.googleLiveApiKeyKey,
        LiveProviderId.openAi => SecureSettingsService.openAiApiKeyKey,
        LiveProviderId.deepgram => SecureSettingsService.deepgramApiKeyKey,
        LiveProviderId.elevenLabs => SecureSettingsService.elevenLabsApiKeyKey,
      };

  /// Human-readable configuration state — never pretends to be connected.
  Future<String> configurationStatus() async {
    final key = await SecureSettingsService.read(keyName);
    if (provider == LiveProviderId.elevenLabs) {
      final agentId =
          await SecureSettingsService.read(
            SecureSettingsService.elevenLabsAgentIdKey,
          ) ??
          '';
      if (agentId.isEmpty) {
        return 'Not configured — set your ElevenLabs agent ID in Settings > Voice & Live.';
      }
      if (key == null || key.isEmpty) {
        return 'Agent ID set, API key missing — set it in Settings > Voice & Live to use a signed URL (or leave the key empty and use the public agent).';
      }
      return 'Configured — agent $agentId.';
    }
    if (key == null || key.isEmpty) {
      return 'Not configured — no ${provider.shortLabel} API key in Settings > Voice & Live.';
    }
    if (model.isEmpty) return 'Not configured — no model selected.';
    return 'Configured — ${provider.shortLabel} · $model · voice $voice.';
  }

  Future<bool> get isConfigured async {
    if (provider == LiveProviderId.elevenLabs) {
      final agentId =
          await SecureSettingsService.read(
            SecureSettingsService.elevenLabsAgentIdKey,
          ) ??
          '';
      return agentId.isNotEmpty;
    }
    final key = await SecureSettingsService.read(keyName);
    return key != null && key.isNotEmpty && model.isNotEmpty;
  }
}
