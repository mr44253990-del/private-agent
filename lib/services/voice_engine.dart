import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_piper_tts/flutter_piper_tts.dart';
import '../services/avatar_state_service.dart';
import '../services/secure_settings_service.dart';
import 'voice_model_manager.dart';

/// Hands-free voice engine (Phase 1 item (e)).
///
/// Loop: mic stays open → VAD/silence ~700 ms = end of utterance →
/// auto-send → LLM streams → TTS speaks sentence-by-sentence → barge-in:
/// user speech while TTS speaks stops TTS instantly.
///
/// Engines (open-source first, cloud with free tier, system fallback):
/// STT: Vosk (offline — PLUGIN NOT INSTALLED, see VoskSttEngine) /
///      Groq Whisper / Deepgram / AssemblyAI / System (Google, labelled
///      "not private").
/// TTS: Piper (offline, on-demand voice) / ElevenLabs / Cartesia /
///      System (on-device flutter_tts).
/// Edge-TTS was evaluated and NOT implemented: it has no stable public
/// REST API (unofficial WebSocket protocol) — see Phase 2 doc.
///
/// If an offline plugin fails to build or a model is missing, the engine
/// reports "not available" and the UI falls back to System STT/TTS with a
/// visible label — never a silent downgrade.
enum SttEngineId { system, vosk, groq, deepgram, assemblyAi }

extension SttEngineIdLabel on SttEngineId {
  String get label => switch (this) {
    SttEngineId.system => 'System (Google — not private)',
    SttEngineId.vosk => 'Vosk (offline)',
    SttEngineId.groq => 'Groq Whisper (cloud)',
    SttEngineId.deepgram => 'Deepgram (cloud)',
    SttEngineId.assemblyAi => 'AssemblyAI (cloud)',
  };
  static SttEngineId fromId(String? id) =>
      SttEngineId.values.firstWhere((e) => e.name == id, orElse: () => SttEngineId.system);
}

enum TtsEngineId { system, piper, elevenLabs, cartesia }

extension TtsEngineIdLabel on TtsEngineId {
  String get label => switch (this) {
    TtsEngineId.system => 'System (on-device)',
    TtsEngineId.piper => 'Piper (offline)',
    TtsEngineId.elevenLabs => 'ElevenLabs (cloud)',
    TtsEngineId.cartesia => 'Cartesia (cloud)',
  };
  static TtsEngineId fromId(String? id) =>
      TtsEngineId.values.firstWhere((e) => e.name == id, orElse: () => TtsEngineId.system);
}

class VoiceSettings {
  bool handsFree;
  SttEngineId sttEngine;
  TtsEngineId ttsEngine;
  String language; // 'en' or 'bn'
  int vadSilenceMs;
  double ttsRate;
  double ttsPitch;
  String elevenLabsVoiceId;
  String cartesiaVoiceId;
  /// System TTS voice name (flutter_tts voice `name`, '' = device default).
  /// Phase 2 fix: this field did not exist at all — there was no way to
  /// pick a system voice, and no code ever called setVoice, so any voice
  /// choice could never take effect.
  String systemTtsVoiceName;

  VoiceSettings({
    this.handsFree = true,
    this.sttEngine = SttEngineId.system,
    this.ttsEngine = TtsEngineId.system,
    this.language = 'en',
    this.vadSilenceMs = 700,
    this.ttsRate = 0.5,
    this.ttsPitch = 1.0,
    this.elevenLabsVoiceId = '21m00Tcm4TlvDq8ikWAM',
    this.cartesiaVoiceId = '',
    this.systemTtsVoiceName = '',
  });

  static Future<VoiceSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return VoiceSettings(
      handsFree: prefs.getBool('voice_handsfree') ?? true,
      sttEngine: SttEngineIdLabel.fromId(prefs.getString('voice_stt_engine')),
      ttsEngine: TtsEngineIdLabel.fromId(prefs.getString('voice_tts_engine')),
      language: prefs.getString('voice_language') ?? 'en',
      vadSilenceMs: prefs.getInt('voice_vad_silence_ms') ?? 700,
      ttsRate: prefs.getDouble('voice_tts_rate') ?? 0.5,
      ttsPitch: prefs.getDouble('voice_tts_pitch') ?? 1.0,
      elevenLabsVoiceId:
          prefs.getString('voice_elevenlabs_voice') ?? '21m00Tcm4TlvDq8ikWAM',
      cartesiaVoiceId: prefs.getString('voice_cartesia_voice') ?? '',
      systemTtsVoiceName: prefs.getString('voice_system_tts_voice') ?? '',
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('voice_handsfree', handsFree);
    await prefs.setString('voice_stt_engine', sttEngine.name);
    await prefs.setString('voice_tts_engine', ttsEngine.name);
    await prefs.setString('voice_language', language);
    await prefs.setInt('voice_vad_silence_ms', vadSilenceMs);
    await prefs.setDouble('voice_tts_rate', ttsRate);
    await prefs.setDouble('voice_tts_pitch', ttsPitch);
    await prefs.setString('voice_elevenlabs_voice', elevenLabsVoiceId);
    await prefs.setString('voice_cartesia_voice', cartesiaVoiceId);
    await prefs.setString('voice_system_tts_voice', systemTtsVoiceName);
  }

  String get sttLocale => language == 'bn' ? 'bn-BD' : 'en-US';
}

/// One-shot STT result sink used by the engine loop.
typedef OnPartial = void Function(String partial, bool isFinal);

/// Abstract speech recogniser. Implementations own the mic while active.
abstract class SttEngine {
  String get id;
  Future<bool> get isAvailable;
  String get unavailableReason;
  Future<void> start({
    required String locale,
    required OnPartial onResult,
    required void Function() onSpeechStart,
  });
  Future<void> stop();
}

/// System recogniser (Android SpeechRecognizer, usually Google).
/// Labelled "not private" in the UI because audio leaves the device.
class SystemSttEngine implements SttEngine {
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _ready = false;

  @override
  String get id => SttEngineId.system.name;

  @override
  Future<bool> get isAvailable async {
    _ready = await _speech.initialize(
      onError: (_) {},
      onStatus: (_) {},
    );
    return _ready;
  }

  @override
  String get unavailableReason => 'System speech recognition is not available on this device.';

  @override
  Future<void> start({
    required String locale,
    required OnPartial onResult,
    required void Function() onSpeechStart,
  }) async {
    if (!_ready) {
      _ready = await _speech.initialize(onError: (_) {});
      if (!_ready) return;
    }
    var notified = false;
    await _speech.listen(
      localeId: locale,
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        pauseFor: const Duration(seconds: 30),
        listenFor: const Duration(minutes: 5),
        onDevice: false,
        cancelOnError: false,
      ),
      onResult: (r) {
        if (!notified && r.recognizedWords.isNotEmpty) {
          notified = true;
          onSpeechStart();
        }
        onResult(r.recognizedWords, r.finalResult);
      },
      onSoundLevelChange: (level) {
        if (level > -25 && !notified) {
          notified = true;
          onSpeechStart();
        }
      },
    );
  }

  @override
  Future<void> stop() async {
    try {
      await _speech.stop();
    } catch (_) {}
  }
}

/// Vosk offline recogniser — NOT INSTALLED in this build (honest fallback).
///
/// vosk_flutter 0.3.48 (last updated 2023) pins `http ^0.13.5` and
/// `permission_handler ^10.2.0`, which conflict with this app's
/// `http ^1.4.0` / `permission_handler ^11.4.0` — pub resolution fails.
/// The model download manager (VoiceModelManager) still downloads and
/// extracts Vosk models into app docs/models/<name>, so re-enabling Vosk
/// later is a one-plugin change (add a maintained Vosk plugin and wire
/// this class to it). Until then the engine reports unavailable and the
/// VoiceEngine falls back to System STT with a visible label — never a
/// silent downgrade. Cloud STT (Groq Whisper etc.) remains available.
class VoskSttEngine implements SttEngine {
  @override
  String get id => SttEngineId.vosk.name;

  @override
  Future<bool> get isAvailable async => false;

  @override
  String get unavailableReason =>
      'Vosk is not installed in this build: vosk_flutter 0.3.48 pins old '
      'http/permission_handler versions that conflict with the app. '
      'Use Groq Whisper, Deepgram, AssemblyAI or System STT instead.';

  @override
  Future<void> start({
    required String locale,
    required OnPartial onResult,
    required void Function() onSpeechStart,
  }) async {
    throw Exception(unavailableReason);
  }

  @override
  Future<void> stop() async {}
}

/// Cloud STT via a recorded WAV file: record with VAD silence detection,
/// then upload to Groq Whisper / Deepgram / AssemblyAI.
class CloudSttEngine implements SttEngine {
  final SttEngineId provider;
  final VoiceSettings settings;
  final AudioRecorder _recorder = AudioRecorder();
  Timer? _silenceTimer;
  DateTime _lastLoud = DateTime.now();
  bool _recording = false;
  OnPartial? _onResult;
  void Function()? _onSpeechStart;
  StreamSubscription<Amplitude>? _ampSub;
  String? _currentPath;

  CloudSttEngine(this.provider, this.settings);

  @override
  String get id => provider.name;

  String get _keyName => switch (provider) {
    SttEngineId.groq => SecureSettingsService.groqApiKeyKey,
    SttEngineId.deepgram => SecureSettingsService.deepgramApiKeyKey,
    SttEngineId.assemblyAi => SecureSettingsService.assemblyAiApiKeyKey,
    _ => '',
  };

  @override
  Future<bool> get isAvailable async {
    final key = await SecureSettingsService.read(_keyName);
    return key != null && key.isNotEmpty;
  }

  @override
  String get unavailableReason =>
      'No API key for ${provider.label} in Settings > Voice.';

  @override
  Future<void> start({
    required String locale,
    required OnPartial onResult,
    required void Function() onSpeechStart,
  }) async {
    _onResult = onResult;
    _onSpeechStart = onSpeechStart;
    if (!await _recorder.hasPermission()) return;
    final docs = await getApplicationDocumentsDirectory();
    _currentPath =
        '${docs.path}/voice_capture_${DateTime.now().millisecondsSinceEpoch}.wav';
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: true,
        noiseSuppress: true,
      ),
      path: _currentPath!,
    );
    _recording = true;
    _lastLoud = DateTime.now();
    var notified = false;
    // record 7.x: amplitude arrives via onAmplitudeChanged(interval).
    _ampSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((a) {
          // Amplitude.current is dBFS (negative). Speech is roughly > -35 dB.
          if (a.current > -35) {
            _lastLoud = DateTime.now();
            if (!notified) {
              notified = true;
              _onSpeechStart?.call();
            }
          }
        });
    _silenceTimer = Timer.periodic(const Duration(milliseconds: 100), (_) async {
      if (!_recording) return;
      final silentFor = DateTime.now().difference(_lastLoud).inMilliseconds;
      if (silentFor >= settings.vadSilenceMs) {
        await _finishUtterance(locale);
      }
    });
  }

  Future<void> _finishUtterance(String locale) async {
    if (!_recording) return;
    _recording = false;
    _silenceTimer?.cancel();
    await _ampSub?.cancel();
    final path = await _recorder.stop();
    if (path == null) return;
    final file = File(path);
    if (!await file.exists() || await file.length() < 2000) {
      // Too short to be speech — restart listening.
      await start(locale: locale, onResult: _onResult!, onSpeechStart: _onSpeechStart!);
      return;
    }
    try {
      final text = await _transcribe(file, locale);
      if (text.trim().isNotEmpty) _onResult?.call(text.trim(), true);
    } catch (_) {
      // Transcription failed — restart listening silently.
    }
    if (_recording == false && _onResult != null) {
      // Keep the loop going for the next utterance.
      try {
        await start(locale: locale, onResult: _onResult!, onSpeechStart: _onSpeechStart!);
      } catch (_) {}
    }
  }

  Future<String> _transcribe(File file, String locale) async {
    final key = await SecureSettingsService.read(_keyName) ?? '';
    final lang = locale.startsWith('bn') ? 'bn' : 'en';
    switch (provider) {
      case SttEngineId.groq:
        final req = http.MultipartRequest(
          'POST',
          Uri.parse('https://api.groq.com/openai/v1/audio/transcriptions'),
        );
        req.headers['Authorization'] = 'Bearer $key';
        req.fields['model'] = 'whisper-large-v3-turbo';
        req.fields['language'] = lang;
        req.fields['response_format'] = 'json';
        req.files.add(await http.MultipartFile.fromPath('file', file.path));
        final res = await req.send().timeout(const Duration(seconds: 60));
        final body = await res.stream.bytesToString();
        if (res.statusCode != 200) throw Exception('Groq STT ${res.statusCode}');
        return (jsonDecode(body) as Map)['text'] as String? ?? '';
      case SttEngineId.deepgram:
        final res = await http
            .post(
              Uri.parse(
                'https://api.deepgram.com/v1/listen?model=nova-3&language=$lang&smart_format=true',
              ),
              headers: {
                'Authorization': 'Token $key',
                'Content-Type': 'audio/wav',
              },
              body: await file.readAsBytes(),
            )
            .timeout(const Duration(seconds: 60));
        if (res.statusCode != 200) throw Exception('Deepgram ${res.statusCode}');
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final channels = data['results']?['channels'] as List?;
        return channels?[0]?['alternatives']?[0]?['transcript'] as String? ?? '';
      case SttEngineId.assemblyAi:
        final upload = await http
            .post(
              Uri.parse('https://api.assemblyai.com/v2/upload'),
              headers: {'Authorization': key},
              body: await file.readAsBytes(),
            )
            .timeout(const Duration(seconds: 60));
        if (upload.statusCode != 200) throw Exception('AssemblyAI upload ${upload.statusCode}');
        final uploadUrl = (jsonDecode(upload.body) as Map)['upload_url'] as String;
        final create = await http
            .post(
              Uri.parse('https://api.assemblyai.com/v2/transcript'),
              headers: {
                'Authorization': key,
                'Content-Type': 'application/json',
              },
              body: jsonEncode({'audio_url': uploadUrl, 'language_code': lang}),
            )
            .timeout(const Duration(seconds: 30));
        final id = (jsonDecode(create.body) as Map)['id'] as String;
        for (var i = 0; i < 40; i++) {
          await Future.delayed(const Duration(seconds: 3));
          final poll = await http
              .get(
                Uri.parse('https://api.assemblyai.com/v2/transcript/$id'),
                headers: {'Authorization': key},
              )
              .timeout(const Duration(seconds: 15));
          final pollData = jsonDecode(poll.body) as Map<String, dynamic>;
          if (pollData['status'] == 'completed') {
            return pollData['text'] as String? ?? '';
          }
          if (pollData['status'] == 'error') throw Exception('AssemblyAI error');
        }
        throw Exception('AssemblyAI timed out');
      default:
        throw Exception('Unsupported cloud STT provider');
    }
  }

  @override
  Future<void> stop() async {
    _recording = false;
    _silenceTimer?.cancel();
    await _ampSub?.cancel();
    try {
      if (await _recorder.isRecording()) await _recorder.stop();
    } catch (_) {}
  }
}

/// Abstract speech synthesiser.
abstract class TtsEngine {
  String get id;
  Future<bool> get isAvailable;
  String get unavailableReason;
  /// Speaks [text] fully. Must return promptly on [stop].
  Future<void> speak(String text, VoiceSettings settings);
  Future<void> stop();
}

/// On-device system TTS.
///
/// Phase 2 voice-persistence fix: the old implementation configured
/// language/rate/pitch exactly ONCE per engine instance behind a
/// `_configured` flag, and never called `setVoice` at all — so a voice
/// (or rate/pitch) change made in Settings had no effect on the engine
/// that was already running, and the choice silently reverted on the
/// next launch. Now every [speak] re-applies language, rate, pitch AND
/// the saved voice name, so the persisted choice is what you hear.
class SystemTtsEngine implements TtsEngine {
  final FlutterTts _tts = FlutterTts();
  Completer<void>? _done;
  bool _handlersConfigured = false;

  @override
  String get id => TtsEngineId.system.name;

  @override
  Future<bool> get isAvailable async => true;

  @override
  String get unavailableReason => '';

  /// Names of the voices the device offers (for the Settings dropdown).
  static Future<List<String>> fetchVoiceNames() async {
    try {
      final tts = FlutterTts();
      final voices = await tts.getVoices;
      final names = <String>[];
      for (final v in voices) {
        final name = (v as Map?)?['name']?.toString();
        if (name != null && name.isNotEmpty) names.add(name);
      }
      names.sort();
      return names;
    } catch (_) {
      return [];
    }
  }

  Future<void> _configure(VoiceSettings s) async {
    if (!_handlersConfigured) {
      await _tts.awaitSpeakCompletion(true);
      _tts.setCompletionHandler(() => _done?.complete());
      _tts.setCancelHandler(() => _done?.complete());
      _tts.setErrorHandler((_) => _done?.complete());
      _handlersConfigured = true;
    }
    // Applied on EVERY speak, not once — this is the persistence fix.
    await _tts.setLanguage(s.sttLocale);
    await _tts.setSpeechRate(s.ttsRate);
    await _tts.setPitch(s.ttsPitch);
    await _tts.setVolume(1.0);
    if (s.systemTtsVoiceName.isNotEmpty) {
      try {
        await _tts.setVoice({
          'name': s.systemTtsVoiceName,
          'locale': s.sttLocale,
        });
      } catch (_) {
        // Unknown voice name on this device — fall back to default.
      }
    }
  }

  @override
  Future<void> speak(String text, VoiceSettings settings) async {
    await _configure(settings);
    _done = Completer<void>();
    await _tts.speak(text);
    await _done!.future.timeout(
      Duration(seconds: 5 + text.length ~/ 8),
      onTimeout: () {},
    );
  }

  @override
  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
    if (_done != null && !_done!.isCompleted) _done!.complete();
  }
}

/// Piper offline TTS. Model + .onnx.json are downloaded on demand.
///
/// CRASHFIX (2026-11-30, RunCloud): the Piper native library
/// (libdart_piper_tts_native.so, ONNX Runtime) ships arm64-only. An
/// arm64-only APK installed on an x86_64 emulator crashed at launch with
/// `UnsatisfiedLinkError: libflutter.so is for EM_AARCH64 instead of
/// EM_X86_64` — because the APK had no x86_64 libflutter.so at all. The
/// build now targets arm64+x86_64, and Piper is explicitly gated to
/// arm64 here: on any other ABI it reports unavailable (before touching
/// the filesystem or FFI) so VoiceEngine falls back to System TTS
/// instead of ever trying to load the native library.
class PiperTtsEngine implements TtsEngine {
  PiperTTS? _tts;

  /// True only where the Piper native library exists (arm64 Android).
  static bool get piperNativeSupported =>
      Abi.current() == Abi.androidArm64;

  @override
  String get id => TtsEngineId.piper.name;

  @override
  Future<bool> get isAvailable async {
    if (!piperNativeSupported) return false;
    final path = await VoiceModelManager.downloadedModelPath('piper', 'en');
    return path != null;
  }

  @override
  String get unavailableReason => !piperNativeSupported
      ? 'Piper offline voice is arm64-only; this device is ${Abi.current()}, so System TTS is used instead.'
      : 'No Piper voice downloaded yet. Download one in Settings > Voice > Offline models.';

  @override
  Future<void> speak(String text, VoiceSettings settings) async {
    _tts ??= await _create(settings);
    if (_tts == null) throw Exception(unavailableReason);
    // waitForCompletion serialises sentences in the engine queue.
    await _tts!.speak(text, waitForCompletion: true);
  }

  Future<PiperTTS?> _create(VoiceSettings settings) async {
    if (!piperNativeSupported) return null;
    final lang = settings.language;
    final modelPath = await VoiceModelManager.downloadedModelPath('piper', lang);
    if (modelPath == null) return null;
    final configPath = '$modelPath.json';
    if (!await File(configPath).exists()) return null;
    try {
      return await PiperTTS.create(modelPath: modelPath, configPath: configPath);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _tts?.stop();
    } catch (_) {}
  }
}

/// Cloud TTS (ElevenLabs / Cartesia): fetch MP3 bytes, play with
/// audioplayers. Stop is immediate (player.stop).
class CloudTtsEngine implements TtsEngine {
  final TtsEngineId provider;
  final AudioPlayer _player = AudioPlayer();
  CloudTtsEngine(this.provider);

  @override
  String get id => provider.name;

  String get _keyName => provider == TtsEngineId.elevenLabs
      ? SecureSettingsService.elevenLabsApiKeyKey
      : SecureSettingsService.cartesiaApiKeyKey;

  @override
  Future<bool> get isAvailable async {
    final key = await SecureSettingsService.read(_keyName);
    if (key == null || key.isEmpty) return false;
    if (provider == TtsEngineId.cartesia) {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getString('voice_cartesia_voice') ?? '').isNotEmpty;
    }
    return true;
  }

  @override
  String get unavailableReason =>
      'No API key${provider == TtsEngineId.cartesia ? ' or voice id' : ''} for ${provider.label} in Settings > Voice.';

  @override
  Future<void> speak(String text, VoiceSettings settings) async {
    final key = await SecureSettingsService.read(_keyName) ?? '';
    final bytes = provider == TtsEngineId.elevenLabs
        ? await _elevenLabs(text, key, settings)
        : await _cartesia(text, key, settings);
    if (bytes.isEmpty) return;
    final done = Completer<void>();
    late final StreamSubscription<void> sub;
    sub = _player.onPlayerComplete.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    await _player.play(BytesSource(Uint8List.fromList(bytes)));
    await done.future.timeout(
      Duration(seconds: 10 + text.length ~/ 8),
      onTimeout: () {},
    );
    await sub.cancel();
  }

  Future<List<int>> _elevenLabs(
    String text,
    String key,
    VoiceSettings settings,
  ) async {
    final voiceId = settings.elevenLabsVoiceId;
    final res = await http
        .post(
          Uri.parse(
            'https://api.elevenlabs.io/v1/text-to-speech/$voiceId/stream?output_format=mp3_44100_128',
          ),
          headers: {'xi-api-key': key, 'Content-Type': 'application/json'},
          body: jsonEncode({
            'text': text,
            'model_id': 'eleven_flash_v2_5',
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw Exception('ElevenLabs ${res.statusCode}');
    return res.bodyBytes;
  }

  Future<List<int>> _cartesia(
    String text,
    String key,
    VoiceSettings settings,
  ) async {
    final res = await http
        .post(
          Uri.parse('https://api.cartesia.ai/tts/bytes'),
          headers: {
            'X-API-Key': key,
            'Cartesia-Version': '2025-04-16',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'model_id': 'sonic-3',
            'transcript': text,
            'voice': {
              'mode': 'id',
              'id': settings.cartesiaVoiceId,
            },
            'output_format': {
              'container': 'mp3',
              'bit_rate': 128000,
              'sample_rate': 44100,
            },
            'language': settings.language,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw Exception('Cartesia ${res.statusCode}');
    return res.bodyBytes;
  }

  @override
  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }
}

/// The hands-free loop. Owns STT + TTS + VAD timing + barge-in.
///
/// Usage (Home / overlay):
///   engine.onTranscript = (text) => _sendMessage(text);
///   await engine.startHandsFree();
///   engine.speakStream(aiTextStream); // sentence-by-sentence TTS
///   await engine.stopHandsFree();
class VoiceEngine {
  VoiceSettings settings;
  final AvatarStateService avatar = AvatarStateService.instance;

  VoiceEngine(this.settings);

  SttEngine? _stt;
  TtsEngine? _tts;
  bool _handsFree = false;
  bool _speaking = false;
  bool _bargeInStop = false;
  Timer? _silenceTimer;
  DateTime _lastPartialAt = DateTime.now();
  String _currentPartial = '';
  bool _hasSpeech = false;

  /// Called with the final transcript when an utterance auto-sends.
  void Function(String text)? onTranscript;

  /// Called when the engine cannot start (e.g. no model / no key).
  void Function(String reason)? onEngineUnavailable;

  bool get isHandsFree => _handsFree;
  bool get isSpeaking => _speaking;

  /// Phase 2 voice-persistence fix: swap in freshly loaded settings and
  /// drop the cached engines so the next utterance is built from the new
  /// settings (new voice, new engine, new rate/pitch). Home calls this
  /// whenever Settings returns or the app resumes, so a voice change in
  /// Settings takes effect immediately — no restart, no stale voice.
  Future<void> applySettings(VoiceSettings fresh) async {
    final wasHandsFree = _handsFree;
    if (wasHandsFree) await stopHandsFree();
    settings = fresh;
    _stt = null;
    _tts = null;
    if (wasHandsFree && fresh.handsFree) await startHandsFree();
  }

  SttEngine _buildStt() => switch (settings.sttEngine) {
    SttEngineId.vosk => VoskSttEngine(),
    SttEngineId.groq || SttEngineId.deepgram || SttEngineId.assemblyAi =>
      CloudSttEngine(settings.sttEngine, settings),
    _ => SystemSttEngine(),
  };

  TtsEngine _buildTts() => switch (settings.ttsEngine) {
    TtsEngineId.piper => PiperTtsEngine(),
    TtsEngineId.elevenLabs || TtsEngineId.cartesia =>
      CloudTtsEngine(settings.ttsEngine),
    _ => SystemTtsEngine(),
  };

  Future<bool> _ensureStt() async {
    _stt = _buildStt();
    if (!await _stt!.isAvailable) {
      onEngineUnavailable?.call(
        '${_stt!.id} unavailable: ${_stt!.unavailableReason} Falling back to System STT.',
      );
      _stt = SystemSttEngine();
      if (!await _stt!.isAvailable) return false;
    }
    return true;
  }

  Future<bool> _ensureTts() async {
    _tts = _buildTts();
    if (!await _tts!.isAvailable) {
      onEngineUnavailable?.call(
        '${_tts!.id} unavailable: ${_tts!.unavailableReason} Falling back to System TTS.',
      );
      _tts = SystemTtsEngine();
    }
    return true;
  }

  /// Start the continuous hands-free loop. Mic stays open between turns.
  Future<void> startHandsFree() async {
    if (_handsFree) return;
    if (!await _ensureStt()) return;
    _handsFree = true;
    _hasSpeech = false;
    _currentPartial = '';
    avatar.set(AvatarState.listening, status: 'Listening…');
    _silenceTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!_handsFree || !_hasSpeech || _currentPartial.trim().isEmpty) return;
      final silentFor = DateTime.now().difference(_lastPartialAt).inMilliseconds;
      if (silentFor >= settings.vadSilenceMs) {
        final text = _currentPartial.trim();
        _currentPartial = '';
        _hasSpeech = false;
        avatar.set(AvatarState.thinking, status: 'Thinking…');
        onTranscript?.call(text);
      }
    });
    await _stt!.start(
      locale: settings.sttLocale,
      onResult: _onSttResult,
      onSpeechStart: () {
        if (_speaking) {
          // Barge-in: user spoke while TTS was speaking — stop TTS now.
          _bargeInStop = true;
          _tts?.stop();
          _speaking = false;
          avatar.set(AvatarState.listening, status: 'Listening…');
        }
      },
    );
  }

  void _onSttResult(String text, bool isFinal) {
    if (text.isEmpty) return;
    _currentPartial = text;
    _lastPartialAt = DateTime.now();
    _hasSpeech = true;
    if (isFinal && !_speaking) {
      final finalText = _currentPartial.trim();
      _currentPartial = '';
      _hasSpeech = false;
      avatar.set(AvatarState.thinking, status: 'Thinking…');
      onTranscript?.call(finalText);
    } else if (!_speaking) {
      avatar.set(AvatarState.listening, status: 'Listening…');
    }
  }

  Future<void> stopHandsFree() async {
    _handsFree = false;
    _silenceTimer?.cancel();
    await _stt?.stop();
    await stopSpeaking();
    avatar.idle();
  }

  /// Speak LLM output sentence-by-sentence as it streams. Sentences are
  /// split on . ! ? and the Bengali dari ।. Never waits for the full reply.
  Future<void> speakStream(Stream<String> textStream) async {
    await _ensureTts();
    _bargeInStop = false;
    _speaking = true;
    avatar.set(AvatarState.speaking, status: 'Speaking…');
    final buffer = StringBuffer();
    await for (final chunk in textStream) {
      if (_bargeInStop || !_handsFree && !_speaking) break;
      buffer.write(chunk);
      final sentences = _extractCompleteSentences(buffer.toString());
      if (sentences.$1.isNotEmpty) {
        buffer.clear();
        buffer.write(sentences.$2);
        for (final s in sentences.$1) {
          if (_bargeInStop) break;
          await _speakOne(s);
        }
      }
      if (_bargeInStop) break;
    }
    // Flush the tail.
    final tail = buffer.toString().trim();
    if (tail.isNotEmpty && !_bargeInStop) {
      await _speakOne(tail);
    }
    _speaking = false;
    if (_handsFree) {
      avatar.set(AvatarState.listening, status: 'Listening…');
    } else {
      avatar.idle();
    }
  }

  /// Speak one complete reply (non-streaming path).
  Future<void> speak(String text) async {
    await _ensureTts();
    _bargeInStop = false;
    _speaking = true;
    avatar.set(AvatarState.speaking, status: 'Speaking…');
    final (sentences, _) = _extractCompleteSentences('$text ');
    final toSpeak = sentences.isEmpty ? [text] : sentences;
    for (final s in toSpeak) {
      if (_bargeInStop) break;
      await _speakOne(s);
    }
    _speaking = false;
    if (_handsFree) {
      avatar.set(AvatarState.listening, status: 'Listening…');
    } else {
      avatar.idle();
    }
  }

  Future<void> _speakOne(String sentence) async {
    final s = sentence.trim();
    if (s.isEmpty) return;
    try {
      await _tts!.speak(s, settings);
    } catch (_) {
      // One failed sentence must not kill the reply; try system TTS once.
      try {
        final fallback = SystemTtsEngine();
        await fallback.speak(s, settings);
      } catch (_) {}
    }
  }

  Future<void> stopSpeaking() async {
    _bargeInStop = true;
    _speaking = false;
    await _tts?.stop();
  }

  /// Splits [text] into (complete sentences, remainder).
  static (List<String>, String) _extractCompleteSentences(String text) {
    final sentences = <String>[];
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (c == '.' || c == '!' || c == '?' || c == '।' || c == '\n') {
        final s = text.substring(start, i + 1).trim();
        if (s.isNotEmpty) sentences.add(s);
        start = i + 1;
      }
    }
    return (sentences, text.substring(start));
  }

  /// Quick "Test voice" helper for Settings.
  Future<void> testVoice() async {
    await speak(
      settings.language == 'bn'
          ? 'আসসালামু আলাইকুম, আমি রাকিব অ্যাসিস্ট্যান্ট।'
          : 'Hello, I am Rakib Assistant. How can I help you?',
    );
  }

  void dispose() {
    _silenceTimer?.cancel();
    _stt?.stop();
    _tts?.stop();
  }
}
