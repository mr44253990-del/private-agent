import 'dart:async';
import 'dart:typed_data';
import 'package:record/record.dart';
import '../models/agent_action.dart';
import 'action_handler.dart';
import 'ai_service.dart';
import 'live_errors.dart';
import 'live_providers.dart';
import 'live_session.dart';
import 'live_settings.dart';
import 'secure_settings_service.dart';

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

  /// The model the active session actually connected with (may differ
  /// from [settings.model] after a model-not-found self-heal).
  String? _activeModel;
  String? get activeModel => _activeModel;

  /// Candidate models for a connect attempt: the configured model
  /// first, then the next verified models in catalog order.
  List<String> _candidates() => <String>[
    settings.model,
    ...LiveCatalog.fallbacksAfter(settings.provider, settings.model),
  ].take(3).toList();

  Future<void> start() async {
    if (_running) return;
    if (!await settings.isConfigured) {
      final status = await settings.configurationStatus();
      throw Exception(status);
    }
    // Phase 3 self-heal: if the configured model 404s, retry with the
    // next verified model (max 3 attempts, short backoff). Any other
    // failure (bad key, quota, network) is reported, never retried
    // blindly — a bad key fails every model the same way.
    Object? lastError;
    LiveSession? connected;
    final configuredModel = settings.model;
    for (final model in _candidates()) {
      final attemptSettings = model == settings.model
          ? settings
          : settings.withModel(settings.provider, model);
      final session = buildLiveSession(attemptSettings);
      _session = session;
      _wireSession(session);
      final ready = Completer<String?>();
      final prevConnected = session.onConnected;
      final prevError = session.onError;
      final prevDisconnected = session.onDisconnected;
      session.onConnected = () {
        prevConnected?.call();
        if (!ready.isCompleted) ready.complete(null);
      };
      session.onError = (m) {
        prevError?.call(m);
        if (!ready.isCompleted) ready.complete(m);
      };
      // Phase 5: a silent server close must fail the attempt honestly
      // instead of waiting out the 10 s timeout and proceeding with a
      // dead session as if it were live.
      session.onDisconnected = () {
        prevDisconnected?.call();
        if (!ready.isCompleted) {
          ready.complete('Live server closed the connection.');
        }
      };
      try {
        onStatus?.call('Connecting to ${session.providerLabel}…');
        await session.connect(systemPrompt: settings.effectiveSystemPrompt);
        // Wait for the server's ready signal (or its error) — a
        // connect that only opened the socket is not a live session.
        // Timeout: proceed anyway, the session may still come up.
        final earlyError = await ready.future.timeout(
          const Duration(seconds: 10),
          onTimeout: () => null,
        );
        if (earlyError != null) {
          final kind = classifyLiveFailure(earlyError);
          if (kind == LiveErrorKind.modelNotFound) {
            lastError = Exception(earlyError);
            try {
              await session.disconnect();
            } catch (_) {}
            _session = null;
            await Future<void>.delayed(const Duration(milliseconds: 500));
            continue;
          }
          throw Exception(earlyError);
        }
        connected = session;
        _activeModel = model;
        if (model != configuredModel) {
          // Self-heal persisted: the working model becomes the saved
          // one, so the next session starts with it directly.
          settings.models[settings.provider] = model;
          await settings.save();
          onStatus?.call(
            'Model $configuredModel was not found — switched to $model.',
          );
        }
        break;
      } catch (e) {
        lastError = e;
        final kind = classifyLiveFailure(e);
        try {
          await session.disconnect();
        } catch (_) {}
        _session = null;
        if (kind != LiveErrorKind.modelNotFound) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    final session = connected;
    if (session == null) {
      throw lastError ?? Exception('Live connection failed.');
    }
    _player.start();
    try {
      await _startMic(session);
    } catch (e) {
      // Mic failed after connect: do not leave a live session running
      // with no input — disconnect and report the mic failure.
      await session.disconnect();
      _session = null;
      _activeModel = null;
      rethrow;
    }
    _running = true;
    onStatus?.call('Live — speak now (${session.providerLabel}).');
  }

  /// Wire the per-session callbacks (shared by every retry attempt).
  void _wireSession(LiveSession session) {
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
    _activeModel = null;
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
///
/// Phase 3 — honest + self-healing:
/// - The result says in plain words what failed and why (invalid key /
///   model not found / network / quota / permission), with the raw
///   detail attached — never a fake success, never a swallowed error.
/// - On model-not-found (404) it automatically retries with the next
///   verified model id (max 3 attempts, short backoff) and reports the
///   switch; the working model is saved as the new default.
/// - On auth errors it checks the saved key's format and says when the
///   key does not even look like that provider's key.
/// - Other failures stop after the first attempt with backoff-free
///   plain-word advice (retrying a bad key or an empty quota helps
///   nobody).
Future<LiveTestResult> testLiveConnectionDetailed(
  LiveSettings settings,
) async {
  if (!await settings.isConfigured) {
    return LiveTestResult(
      success: false,
      message: await settings.configurationStatus(),
      kind: LiveErrorKind.notConfigured,
    );
  }
  final candidates = <String>[
    settings.model,
    ...LiveCatalog.fallbacksAfter(settings.provider, settings.model),
  ].take(3).toList();
  final attempted = <String>[];
  var attempt = 0;
  for (final model in candidates) {
    attempt++;
    attempted.add(model);
    final attemptSettings = model == settings.model
        ? settings
        : settings.withModel(settings.provider, model);
    final session = buildLiveSession(attemptSettings);
    final done = Completer<String?>();
    session.onConnected = () {
      if (!done.isCompleted) done.complete(null);
    };
    session.onError = (m) {
      if (!done.isCompleted) done.complete(m);
    };
    // Phase 5 (P0): a silent server close used to leave the test hanging
    // until the 20 s timeout with the misleading "the key may be wrong"
    // message. A disconnect is now reported as a disconnection, with
    // its own plain-word message — never blamed on the key.
    session.onDisconnected = () {
      if (!done.isCompleted) done.complete('__disconnected__');
    };
    try {
      await session.connect(systemPrompt: settings.effectiveSystemPrompt);
      final error = await done.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () => '__timeout__',
      );
      await session.disconnect();
      if (error == null) {
        String? switched;
        if (model != settings.model) {
          settings.models[settings.provider] = model;
          await settings.save();
          switched = model;
        }
        return LiveTestResult(
          success: true,
          message: switched == null
              ? 'Connected OK — ${session.providerLabel} ($model) is ready.'
              : 'Connected OK — the configured model "${settings.model}" was not found, so it switched to $model (${session.providerLabel}). The new model is now saved.',
          // kind is meaningless on success; UI only reads it on failure.
          kind: LiveErrorKind.unknown,
          attemptedModels: List<String>.from(attempted),
          switchedToModel: switched,
          attempts: attempt,
        );
      }
      if (error == '__disconnected__') {
        return LiveTestResult(
          success: false,
          message:
              'The live server closed the connection without an error — the session was disconnected, not rejected. This usually means the network or the provider ended the session; the key was not reported as wrong. Tap Retry to try again.',
          kind: LiveErrorKind.network,
          attemptedModels: List<String>.from(attempted),
          attempts: attempt,
          detail:
              'Server closed the WebSocket before the ready signal (onDisconnected).',
        );
      }
      if (error == '__timeout__') {
        return LiveTestResult(
          success: false,
          message:
              'No ready signal in 20s — the server never answered and never closed the connection. The key was not reported as wrong: this looks like a slow or blocked network (on some emulators the Live WebSocket path is blackholed). Check the network, then tap Retry.',
          kind: LiveErrorKind.network,
          attemptedModels: List<String>.from(attempted),
          attempts: attempt,
          detail: 'Timed out waiting for the server ready signal.',
        );
      }
      final kind = classifyLiveFailure(error);
      if (kind == LiveErrorKind.modelNotFound &&
          attempt < candidates.length) {
        await Future<void>.delayed(
          Duration(milliseconds: 500 * attempt),
        );
        continue;
      }
      return LiveTestResult(
        success: false,
        message: await _failureMessage(settings, kind, error),
        kind: kind,
        attemptedModels: List<String>.from(attempted),
        attempts: attempt,
        detail: error,
      );
    } catch (e) {
      try {
        await session.disconnect();
      } catch (_) {}
      final kind = classifyLiveFailure(e);
      if (kind == LiveErrorKind.modelNotFound &&
          attempt < candidates.length) {
        await Future<void>.delayed(
          Duration(milliseconds: 500 * attempt),
        );
        continue;
      }
      return LiveTestResult(
        success: false,
        message: await _failureMessage(settings, kind, e.toString()),
        kind: kind,
        attemptedModels: List<String>.from(attempted),
        attempts: attempt,
        detail: e.toString(),
      );
    }
  }
  return LiveTestResult(
    success: false,
    message:
        'Connection failed: none of the verified models (${attempted.join(', ')}) worked on ${settings.provider.shortLabel}. Check the key and the model in Settings > Voice & Live, then tap Retry.',
    kind: LiveErrorKind.modelNotFound,
    attemptedModels: attempted,
    attempts: attempt,
  );
}

/// Plain-word failure message, with the key-format hint appended on
/// auth errors so a typo is obvious.
Future<String> _failureMessage(
  LiveSettings settings,
  LiveErrorKind kind,
  String raw,
) async {
  var message = liveErrorExplanation(kind, settings.provider);
  if (kind == LiveErrorKind.invalidKey) {
    String? key;
    try {
      key = await SecureSettingsService.read(settings.keyName);
    } catch (_) {}
    final hint = keyFormatHint(settings.provider, key);
    if (hint != null) message = '$message $hint';
  }
  if (kind == LiveErrorKind.modelNotFound) {
    message =
        '$message Tried: ${settings.model}. If every verified model fails, the provider may have renamed its models — check the provider docs.';
  }
  return message;
}

/// Backwards-compatible String form (used by older call sites).
Future<String> testLiveConnection(LiveSettings settings) async {
  final result = await testLiveConnectionDetailed(settings);
  return result.message;
}
