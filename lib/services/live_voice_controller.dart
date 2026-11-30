import 'dart:async';
import 'dart:typed_data';
import 'package:record/record.dart';
import '../models/agent_action.dart';
import 'action_handler.dart';
import 'ai_service.dart';
import 'live_providers.dart';
import 'live_session.dart';
import 'live_settings.dart';

/// Upsample PCM16 mono 16 kHz -> 24 kHz by linear interpolation
/// (OpenAI Realtime takes 24 kHz input). Pure Dart, no dependency.
Uint8List resample16kTo24k(Uint8List pcm16k) {
  final input = pcm16k.buffer.asInt16List();
  final outLen = (input.length * 3 / 2).ceil();
  final out = Int16List(outLen);
  for (var i = 0; i < outLen; i++) {
    final pos = i * 2 / 3;
    final idx = pos.floor();
    final frac = pos - idx;
    final a = input[idx];
    final b = idx + 1 < input.length ? input[idx + 1] : a;
    out[i] = (a + (b - a) * frac).round().clamp(-32768, 32767);
  }
  return Uint8List.view(out.buffer);
}

/// Owns one live-voice conversation: mic -> live provider -> speaker,
/// with barge-in and tool-call execution.
///
/// Relay mode (LiveSettings.relayMode): the assistant is only a relay —
/// the user's live speech goes to the live model, the model decides and
/// speaks, and its text/actions are executed by the assistant. The
/// controller reports every model transcript + executed action through
/// [onRelayText] / [onRelayAction] so Home can show and run them; in
/// normal mode the same callbacks feed the voice bubble.
class LiveVoiceController {
  final LiveSettings settings;
  final ActionHandler actionHandler;
  final AiService? aiService;

  LiveSession? _session;
  final PcmPlayer _player = PcmPlayer();
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _micSub;
  bool _running = false;
  bool _userSpeaking = false;
  String _partialUser = '';
  String _partialModel = '';

  void Function(String text, bool isFinal, bool isUser)? onTranscript;
  void Function(String text)? onRelayText;
  void Function(String actionName, String result)? onRelayAction;
  void Function(String message)? onStatus;
  void Function(String message)? onError;

  LiveVoiceController({
    required this.settings,
    required this.actionHandler,
    this.aiService,
  });

  bool get isRunning => _running;
  LiveProviderId get provider => settings.provider;

  Future<void> start() async {
    if (_running) return;
    if (!await settings.isConfigured) {
      final status = await settings.configurationStatus();
      throw Exception(status);
    }
    final session = buildLiveSession(settings);
    _session = session;
    session.onTranscript = (text, isFinal, isUser) {
      if (text.isEmpty && isFinal) {
        // Interruption marker: stop model playback (barge-in).
        unawaited(_player.stop());
        _player.start();
        return;
      }
      if (isUser) {
        _partialUser = isFinal ? '' : _partialUser + text;
        if (isFinal) {
          _userSpeaking = false;
          onTranscript?.call(text, true, true);
          if (settings.relayMode) onRelayText?.call('You: $text');
        } else {
          onTranscript?.call(text, false, true);
        }
      } else {
        _partialModel = isFinal ? '' : _partialModel + text;
        onTranscript?.call(text, isFinal, false);
        if (settings.relayMode && text.isNotEmpty) {
          onRelayText?.call(text);
        }
      }
    };
    session.onAudio = (pcm, rate) {
      _player.add(pcm, rate);
    };
    session.onToolCall = (name, args) async {
      final result = await actionHandler.execute(
        AgentAction(action: name, params: args, response: ''),
        aiService: aiService,
      );
      final text = result.details ?? (result.success ? 'Done.' : 'Failed.');
      onRelayAction?.call(name, text);
      return text;
    };
    session.onError = (m) => onError?.call(m);
    session.onConnected = () => onStatus?.call('Live connected — ${session.providerLabel}');
    session.onDisconnected = () {
      if (_running) onStatus?.call('Live disconnected.');
    };

    onStatus?.call('Connecting to ${session.providerLabel}…');
    await session.connect(systemPrompt: settings.effectiveSystemPrompt);
    _player.start();
    await _startMic(session);
    _running = true;
    onStatus?.call('Live — speak now (${session.providerLabel}).');
  }

  Future<void> _startMic(LiveSession session) async {
    if (!await _recorder.hasPermission()) {
      throw Exception('Microphone permission is required for live voice.');
    }
    final needs24k = session is OpenAiRealtimeSession;
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: true,
        noiseSuppress: true,
        echoCancel: true,
      ),
    );
    _micSub = stream.listen(
      (chunk) {
        if (!_running && _session == null) return;
        // Barge-in: mic audio while model audio plays stops playback.
        // (Server VAD also interrupts; this is the local fast path.)
        if (chunk.isNotEmpty) {
          _userSpeaking = true;
        }
        if (needs24k) {
          session.sendAudio(resample16kTo24k(chunk));
        } else {
          session.sendAudio(chunk);
        }
      },
      onError: (Object e) => onError?.call('Mic error: $e'),
    );
  }

  /// Send typed text into the live session.
  void sendText(String text) {
    _session?.sendText(text);
  }

  Future<void> stop() async {
    _running = false;
    await _micSub?.cancel();
    _micSub = null;
    try {
      if (await _recorder.isRecording()) await _recorder.stop();
    } catch (_) {}
    await _player.stop();
    await _session?.disconnect();
    _session = null;
    onStatus?.call('Live stopped.');
  }

  Future<void> dispose() async {
    await stop();
    await _player.dispose();
    _recorder.dispose();
  }
}

/// Test a live provider connection without starting the mic: connect,
/// wait for the server's ready signal (or an error), then disconnect.
/// Returns a human-readable result — never claims success it did not see.
Future<String> testLiveConnection(LiveSettings settings) async {
  if (!await settings.isConfigured) {
    return await settings.configurationStatus();
  }
  final session = buildLiveSession(settings);
  final done = Completer<String>();
  session.onConnected = () {
    if (!done.isCompleted) done.complete('Connected OK — ${session.providerLabel} is ready.');
  };
  session.onError = (m) {
    if (!done.isCompleted) done.complete('Connection failed: $m');
  };
  try {
    await session.connect(systemPrompt: settings.effectiveSystemPrompt);
    final result = await done.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () =>
          'No ready signal in 20s — the key may be wrong or the model unavailable. Check Settings > Voice & Live.',
    );
    await session.disconnect();
    return result;
  } catch (e) {
    try {
      await session.disconnect();
    } catch (_) {}
    return 'Connection failed: $e';
  }
}
