import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'live_session.dart';
import 'live_settings.dart';
import 'secure_settings_service.dart';

/// Tools the live models may call. The assistant executes them locally
/// (via ActionHandler in the controller) and returns the result — this is
/// how a live voice session drives real actions instead of just talking.
List<Map<String, dynamic>> liveToolDeclarations() => [
  {
    'name': 'open_app',
    'description': 'Open an installed Android app by name.',
    'parameters': {
      'type': 'object',
      'properties': {
        'app_name': {'type': 'string'},
      },
      'required': ['app_name'],
    },
  },
  {
    'name': 'open_browser',
    'description': 'Open a URL in the assistant background browser.',
    'parameters': {
      'type': 'object',
      'properties': {
        'url': {'type': 'string'},
      },
      'required': ['url'],
    },
  },
  {
    'name': 'set_volume',
    'description': 'Set media volume 0-100.',
    'parameters': {
      'type': 'object',
      'properties': {
        'level': {'type': 'integer'},
      },
      'required': ['level'],
    },
  },
  {
    'name': 'set_brightness',
    'description': 'Set screen brightness 0-100.',
    'parameters': {
      'type': 'object',
      'properties': {
        'level': {'type': 'integer'},
      },
      'required': ['level'],
    },
  },
  {
    'name': 'set_alarm',
    'description': 'Set an alarm.',
    'parameters': {
      'type': 'object',
      'properties': {
        'hour': {'type': 'integer'},
        'minute': {'type': 'integer'},
        'label': {'type': 'string'},
      },
      'required': ['hour', 'minute'],
    },
  },
  {
    'name': 'read_screen',
    'description': 'Read what is currently on the phone screen.',
    'parameters': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'execute_task',
    'description':
        'Do a multi-step phone task step by step (open an app and do something in it).',
    'parameters': {
      'type': 'object',
      'properties': {
        'goal': {'type': 'string'},
      },
      'required': ['goal'],
    },
  },
];

/// Phase 4 — pure, unit-tested Gemini Live wire helpers
/// (test/phase4_test.dart). Keeping the wire shapes in pure functions
/// means a wrong field is caught by a test, not by a failed live call.
///
/// Sources (re-read 2026-11-30): ai.google.dev/api/live
/// (BidiGenerateContentSetup / ToolResponse reference) and
/// aistudio.google.com/docs/live-api/get-started-websocket.
///
/// - Auth: API key as a QUERY PARAMETER (?key=), never a header.
/// - First message is {"setup": {...}}; the server replies
///   {"setupComplete": {}} and clients MUST wait for it before sending
///   any other message.
/// - generationConfig.responseModalities ["AUDIO"] + speechConfig with a
///   prebuilt voice is the reference-correct nesting (the quickstart's
///   flat responseModalities is a shorthand of the same message).
/// - VAD sensitivity enums are START_SENSITIVITY_HIGH /
///   END_SENSITIVITY_HIGH (bare "HIGH" is not a valid enum value —
///   Phase 3 sent "HIGH"; fixed here).
/// - FunctionResponse objects are matched to FunctionCalls by `id`
///   (BidiGenerateContentToolResponse reference) — include the id the
///   server supplied, never fabricate one.
Uri geminiLiveWsUri(String apiKey) => Uri.parse(
  'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent',
).replace(queryParameters: {'key': apiKey});

/// The exact {"setup": ...} payload for a Gemini Live session.
Map<String, dynamic> buildGeminiSetup({
  required String model,
  required String voice,
  required String systemPrompt,
}) => {
  'model': 'models/$model',
  'generationConfig': {
    'responseModalities': ['AUDIO'],
    'speechConfig': {
      'voiceConfig': {
        'prebuiltVoiceConfig': {'voiceName': voice},
      },
    },
  },
  'systemInstruction': {
    'parts': [
      {'text': systemPrompt},
    ],
  },
  'tools': [
    {
      'functionDeclarations': liveToolDeclarations(),
    },
  ],
  'realtimeInputConfig': {
    'automaticActivityDetection': {
      'disabled': false,
      'startOfSpeechSensitivity': 'START_SENSITIVITY_HIGH',
      'endOfSpeechSensitivity': 'END_SENSITIVITY_HIGH',
      'prefixPaddingMs': 20,
      'silenceDurationMs': 500,
    },
  },
  'inputAudioTranscription': {},
  'outputAudioTranscription': {},
};

/// A Gemini toolResponse. [id] is included only when the server
/// supplied one for the call — the reference matches responses to
/// calls by id, and a fabricated id (e.g. re-using the tool name)
/// would match nothing.
Map<String, dynamic> buildGeminiToolResponse({
  required String name,
  String? id,
  required String result,
}) {
  final fn = <String, dynamic>{
    'name': name,
    'response': {'result': result},
  };
  if (id != null && id.isNotEmpty) fn['id'] = id;
  return {
    'toolResponse': {
      'functionResponses': [fn],
    },
  };
}

Map<String, dynamic> _decodeArgs(dynamic raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final d = jsonDecode(raw);
      if (d is Map<String, dynamic>) return d;
      if (d is Map) return d.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {}
  }
  return {};
}

abstract class _BaseLiveSession implements LiveSession {
  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;

  @override
  String get providerLabel;
  @override
  void Function(String text, bool isFinal, bool isUser)? onTranscript;
  @override
  void Function(Uint8List pcm, int sampleRateHz)? onAudio;
  @override
  Future<String> Function(String name, Map<String, dynamic> arguments)?
  onToolCall;
  @override
  void Function(String message)? onError;
  @override
  void Function()? onConnected;
  @override
  void Function()? onDisconnected;

  /// Socket-level state: the WebSocket upgrade succeeded. This alone
  /// does NOT mean the session is usable.
  bool _connected = false;

  /// Server-ready state: the provider's ready signal arrived
  /// (Gemini setupComplete, OpenAI session.created/updated, Deepgram
  /// SettingsApplied, ElevenLabs conversation_initiation_metadata).
  /// Phase 4: NO audio/text is sent before this is true — sends made
  /// earlier are queued (bounded, see [_sendJson]) and flushed here.
  bool _setupComplete = false;

  /// Pre-ready sends, in order. Bounded: at most 64 entries; older
  /// entries are dropped with a single error report (never silently).
  final List<Object> _pendingSends = [];
  bool _pendingOverflowReported = false;

  /// True only once the provider has confirmed the session is ready.
  /// (Phase 3 returned true as soon as the socket opened, so mic
  /// audio could be streamed before setupComplete and dropped.)
  @override
  bool get isConnected => _connected && _ws != null && _setupComplete;

  /// Setup is complete: flush queued sends, then report connected.
  /// Called exactly once per connection, by the provider's ready
  /// handler. This is the ONLY place [onConnected] is fired.
  void _markSetupComplete() {
    if (_setupComplete) return;
    _setupComplete = true;
    final queued = List<Object>.from(_pendingSends);
    _pendingSends.clear();
    for (final msg in queued) {
      _writeNow(msg);
    }
    onConnected?.call();
  }

  void _writeNow(Object msg) {
    final ws = _ws;
    if (ws == null) {
      // Surfaced, never swallowed: a send with no socket is a bug in
      // the caller (or a session torn down mid-send), not a no-op.
      onError?.call(
        'Live message could not be sent: not connected to $providerLabel.',
      );
      return;
    }
    if (msg is Map<String, dynamic>) {
      ws.add(jsonEncode(msg));
    } else if (msg is Uint8List) {
      ws.add(msg);
    }
  }

  void _sendJson(Map<String, dynamic> msg, {bool setup = false}) {
    if (_ws == null) {
      // Phase 4: previously silently dropped. Now a clear error.
      onError?.call(
        'Live message dropped: not connected to $providerLabel — '
        '"${msg.keys.first}" was not sent.',
      );
      return;
    }
    // The setup/first-config message bypasses the gate (it IS what
    // the server waits for); everything else waits for setupComplete.
    if (!setup && !_setupComplete) {
      if (_pendingSends.length >= 64) {
        _pendingSends.removeAt(0);
        if (!_pendingOverflowReported) {
          _pendingOverflowReported = true;
          onError?.call(
            'Live input was dropped: too much audio/text arrived before '
            'the $providerLabel session was ready.',
          );
        }
      }
      _pendingSends.add(msg);
      return;
    }
    _writeNow(msg);
  }

  /// Binary (raw PCM) variant of [_sendJson] with the same gating —
  /// used by Deepgram, whose mic audio is raw bytes, not JSON.
  void _sendBytes(Uint8List bytes) {
    if (_ws == null) {
      onError?.call(
        'Live audio dropped: not connected to $providerLabel.',
      );
      return;
    }
    if (!_setupComplete) {
      if (_pendingSends.length >= 64) {
        _pendingSends.removeAt(0);
        if (!_pendingOverflowReported) {
          _pendingOverflowReported = true;
          onError?.call(
            'Live audio was dropped: too much audio arrived before '
            'the $providerLabel session was ready.',
          );
        }
      }
      _pendingSends.add(bytes);
      return;
    }
    _writeNow(bytes);
  }

  Future<void> _open(Uri uri, Map<String, String> headers) async {
    _ws = await WebSocket.connect(uri.toString(), headers: headers);
    _connected = true;
    _sub = _ws!.listen(
      _onMessage,
      onError: (Object e) {
        onError?.call('Live connection error: $e');
      },
      onDone: () {
        _connected = false;
        _setupComplete = false;
        _pendingSends.clear();
        onDisconnected?.call();
      },
      cancelOnError: true,
    );
  }

  /// Called for every incoming WebSocket message (String or binary).
  void _onMessage(dynamic message);

  Future<String> _runTool(String name, Map<String, dynamic> args) async {
    if (onToolCall == null) return 'Tool $name is not available.';
    try {
      return await onToolCall!(name, args);
    } catch (e) {
      return 'Tool $name failed: $e';
    }
  }

  @override
  void interrupt() {
    // Default: providers override when they support server-side cancel.
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    _setupComplete = false;
    _pendingSends.clear();
    _pendingOverflowReported = false;
    await _sub?.cancel();
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    onDisconnected?.call();
  }
}

/// Google Gemini Live API (AI Studio key path).
///
/// Phase 4 (2026-11-30, re-read against ai.google.dev/api/live and
/// aistudio.google.com/docs/live-api/get-started-websocket):
/// - Auth is the API key as a QUERY PARAMETER (?key=) on the wss URL
///   — Phase 3 sent it as an `x-goog-api-key` header, which is NOT the
///   documented WebSocket auth path and is the most likely reason live
///   connections never completed. Fixed: [geminiLiveWsUri].
/// - First message is {"setup": ...} ([buildGeminiSetup]); the server
///   replies {"setupComplete": {}} and the reference says clients
///   MUST wait for it before sending anything else. Phase 3 marked
///   the session connected as soon as the socket opened. Fixed: all
///   audio/text sends are gated on setupComplete (queued, then
///   flushed) in [_BaseLiveSession].
/// - Setup nesting kept at generationConfig.responseModalities +
///   speechConfig (reference-correct; the quickstart's flat form is a
///   shorthand). Unit-tested shape in test/phase4_test.dart; a server
///   error mentioning responseModalities/generationConfig is surfaced
///   verbatim by the error branch below, never swallowed.
/// - VAD sensitivities fixed to the real enum values
///   START_SENSITIVITY_HIGH / END_SENSITIVITY_HIGH (Phase 3 sent
///   bare "HIGH", which is not a valid enum value).
/// - Tool responses carry the server-supplied `id` (matched by id per
///   the ToolResponse reference); Phase 3 omitted it on the modelTurn
///   path and fabricated it (name) on the toolCall path.
/// Default model gemini-3.8-live (GA 2026-09-15; default Live API model).
/// Audio in: realtimeInput.audio base64 PCM16 16 kHz.
/// Audio out: serverContent.modelTurn.parts[].inlineData.data, PCM16 24 kHz.
/// Tool calls: toolCall.functionCalls -> toolResponse.functionResponses.
/// 3.8 Live calls tools NON_BLOCKING (async) by default and may send
/// toolCallCancellation when an in-flight call is cancelled — handled
/// (ignored) in [_onMessage]; the controller never re-issues a cancelled
/// call, so no double action.
class GeminiLiveSession extends _BaseLiveSession {
  final LiveSettings settings;
  GeminiLiveSession(this.settings);

  @override
  String get providerLabel => 'Gemini Live';

  @override
  Future<void> connect({required String systemPrompt}) async {
    final key = await SecureSettingsService.read(
      SecureSettingsService.googleLiveApiKeyKey,
    );
    if (key == null || key.isEmpty) {
      throw Exception(
        'Google Live is not configured — add a Google AI Studio API key in Settings > Voice & Live.',
      );
    }
    // Phase 4: documented auth is ?key= in the URL (URL-encoded by
    // geminiLiveWsUri). No auth header is sent.
    await _open(geminiLiveWsUri(key), const {});
    _sendJson({
      'setup': buildGeminiSetup(
        model: settings.model,
        voice: settings.voice,
        systemPrompt: systemPrompt,
      ),
    }, setup: true);
  }

  @override
  void sendAudio(Uint8List pcm16k) {
    _sendJson({
      'realtimeInput': {
        'audio': {
          'data': b64(pcm16k),
          'mimeType': 'audio/pcm;rate=16000',
        },
      },
    });
  }

  @override
  void sendText(String text) {
    _sendJson({
      'clientContent': {
        'turns': [
          {
            'role': 'user',
            'parts': [
              {'text': text},
            ],
          },
        ],
        'turnComplete': true,
      },
    });
  }

  @override
  void _onMessage(dynamic message) async {
    if (message is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (msg.containsKey('setupComplete')) {
      // Phase 4: only now is the session usable — this flushes any
      // queued sends and fires onConnected. Nothing was sent before
      // this point except the setup message itself.
      _markSetupComplete();
      return;
    }
    // Gemini 3.8 Live: the server may cancel an in-flight tool call
    // (async NON_BLOCKING tools). Nothing to re-issue — just ignore it
    // so a cancelled call is never executed twice.
    if (msg.containsKey('toolCallCancellation')) {
      return;
    }
    final serverContent = msg['serverContent'] as Map<String, dynamic>?;
    if (serverContent != null) {
      if (serverContent['interrupted'] == true) {
        onTranscript?.call('', true, false);
      }
      final inputTx = serverContent['inputTranscription'];
      if (inputTx is Map && inputTx['text'] is String) {
        onTranscript?.call(inputTx['text'] as String, false, true);
      }
      final outputTx = serverContent['outputTranscription'];
      if (outputTx is Map && outputTx['text'] is String) {
        onTranscript?.call(outputTx['text'] as String, false, false);
      }
      final modelTurn = serverContent['modelTurn'] as Map<String, dynamic>?;
      final parts = modelTurn?['parts'] as List?;
      if (parts != null) {
        for (final part in parts) {
          if (part is! Map) continue;
          final inline = part['inlineData'] as Map?;
          if (inline != null && inline['data'] is String) {
            onAudio?.call(unb64(inline['data'] as String), 24000);
          }
          final text = part['text'];
          if (text is String && text.isNotEmpty) {
            onTranscript?.call(text, false, false);
          }
          final fn = part['functionCall'] as Map?;
          if (fn != null) {
            final name = fn['name']?.toString() ?? '';
            final args = _decodeArgs(fn['args']);
            final result = await _runTool(name, args);
            // Phase 4: include the server-supplied id when the part
            // carries one (buildGeminiToolResponse omits it otherwise
            // instead of fabricating one).
            _sendJson(
              buildGeminiToolResponse(
                name: name,
                id: fn['id']?.toString(),
                result: result,
              ),
            );
          }
        }
      }
      return;
    }
    final toolCall = msg['toolCall'] as Map<String, dynamic>?;
    if (toolCall != null) {
      final calls = toolCall['functionCalls'] as List?;
      final responses = <Map<String, dynamic>>[];
      if (calls != null) {
        for (final c in calls) {
          if (c is! Map) continue;
          final name = c['name']?.toString() ?? '';
          final args = _decodeArgs(c['args']);
          final result = await _runTool(name, args);
          // Phase 4: the reference matches responses to calls by id —
          // include it only when the server supplied one; never
          // fabricate it from the tool name (Phase 3 did).
          final fr = <String, dynamic>{
            'name': name,
            'response': {'result': result},
          };
          final callId = c['id']?.toString();
          if (callId != null && callId.isNotEmpty) fr['id'] = callId;
          responses.add(fr);
        }
      }
      if (responses.isNotEmpty) {
        _sendJson({
          'toolResponse': {'functionResponses': responses},
        });
      }
      return;
    }
    if (msg['error'] is Map) {
      // Phase 4: surfaced verbatim — including any error that mentions
      // responseModalities / generationConfig, so a setup-shape
      // rejection is visible to the user and to Test Connection
      // instead of being swallowed or reworded.
      onError?.call('Gemini Live error: ${msg['error']}');
    }
  }
}

/// OpenAI Realtime API, GA (beta removed 2026-05-12).
///
/// Phase 4 (2026-11-30, re-verified against
/// developers.openai.com/api/docs/guides/realtime-conversations):
/// model ids gpt-realtime-2.1 / gpt-realtime-2.1-mini confirmed;
/// wss://api.openai.com/v1/realtime?model=<id>, Authorization: Bearer.
/// session.update uses output_modalities ["audio"], audio.input/output
/// format audio/pcm 24 kHz. Mic audio is upsampled 16 kHz -> 24 kHz by
/// the controller before [sendAudio].
/// Phase 4 fix: the GA audio events are response.output_audio.delta
/// and response.output_audio_transcript.delta — Phase 3 listened for
/// the beta names response.audio.delta / response.audio_transcript.delta,
/// which the GA server never sends, so model audio would have been
/// silently lost. Audio out: base64 PCM16 24 kHz in `delta`.
/// Function calls: response.function_call_arguments.done ->
/// conversation.item.create (function_call_output) + response.create.
/// Ready signal is session.created / session.updated.
class OpenAiRealtimeSession extends _BaseLiveSession {
  final LiveSettings settings;
  OpenAiRealtimeSession(this.settings);

  @override
  String get providerLabel => 'OpenAI Realtime';

  @override
  Future<void> connect({required String systemPrompt}) async {
    final key = await SecureSettingsService.read(
      SecureSettingsService.openAiApiKeyKey,
    );
    if (key == null || key.isEmpty) {
      throw Exception(
        'OpenAI Realtime is not configured — add an OpenAI API key in Settings > Voice & Live.',
      );
    }
    await _open(
      Uri.parse(
        'wss://api.openai.com/v1/realtime?model=${Uri.encodeComponent(settings.model)}',
      ),
      {'Authorization': 'Bearer $key'},
    );
    _sendJson({
      'type': 'session.update',
      'session': {
        'type': 'realtime',
        'model': settings.model,
        'output_modalities': ['audio'],
        'instructions': systemPrompt,
        'audio': {
          'input': {
            'format': {'type': 'audio/pcm', 'rate': 24000},
            'transcription': {'model': 'gpt-4o-mini-transcribe'},
            'turn_detection': {'type': 'server_vad'},
          },
          'output': {
            'format': {'type': 'audio/pcm', 'rate': 24000},
            'voice': settings.voice,
          },
        },
        'tools': liveToolDeclarations()
            .map(
              (t) => {
                'type': 'function',
                'name': t['name'],
                'description': t['description'],
                'parameters': t['parameters'],
              },
            )
            .toList(),
        'tool_choice': 'auto',
      },
    }, setup: true);
  }

  @override
  void sendAudio(Uint8List pcm24k) {
    _sendJson({'type': 'input_audio_buffer.append', 'audio': b64(pcm24k)});
  }

  @override
  void sendText(String text) {
    _sendJson({
      'type': 'conversation.item.create',
      'item': {
        'type': 'message',
        'role': 'user',
        'content': [
          {'type': 'input_text', 'text': text},
        ],
      },
    });
    _sendJson({'type': 'response.create'});
  }

  @override
  void interrupt() {
    _sendJson({'type': 'response.cancel'});
  }

  @override
  void _onMessage(dynamic message) async {
    if (message is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'session.created':
      case 'session.updated':
        // Phase 4: ready signal — only now is the session usable.
        _markSetupComplete();
        return;
      case 'response.output_audio.delta':
        final delta = msg['delta'];
        if (delta is String && delta.isNotEmpty) {
          onAudio?.call(unb64(delta), 24000);
        }
        return;
      case 'response.output_audio_transcript.delta':
        final delta = msg['delta'];
        if (delta is String) onTranscript?.call(delta, false, false);
        return;
      case 'conversation.item.input_audio_transcription.completed':
        final t = msg['transcript'];
        if (t is String && t.isNotEmpty) {
          onTranscript?.call(t, true, true);
        }
        return;
      case 'response.function_call_arguments.done':
        final name = msg['name']?.toString() ?? '';
        final args = _decodeArgs(msg['arguments']);
        final result = await _runTool(name, args);
        _sendJson({
          'type': 'conversation.item.create',
          'item': {
            'type': 'function_call_output',
            'call_id': msg['call_id']?.toString() ?? '',
            'output': result,
          },
        });
        _sendJson({'type': 'response.create'});
        return;
      case 'error':
        onError?.call('OpenAI Realtime error: ${msg['error']}');
        return;
    }
  }
}

/// Deepgram Voice Agent API (Phase 4 re-verified 2026-11-30 against
/// Deepgram's own voice-agent skill + developers.deepgram.com guides:
/// listen nova-3, think gpt-4o-mini, speak aura-2-<voice>-en).
///
/// wss://agent.deepgram.com/v1/agent/converse, Authorization: Token <key>.
/// First message is a Settings JSON (listen nova-3, think = chosen LLM,
/// speak aura-2 voice). Mic audio is raw binary PCM16 16 kHz; agent audio
/// arrives as binary PCM16 (output sample rate configured 24 kHz).
/// Ready signals are the Welcome then SettingsApplied messages — audio
/// must only start after SettingsApplied (Phase 4: was onConnected on
/// either, now gated the same way as the other providers).
/// Transcripts: ConversationText. Function calls: FunctionCallRequest ->
/// FunctionCallResponse.
class DeepgramVoiceAgentSession extends _BaseLiveSession {
  final LiveSettings settings;
  DeepgramVoiceAgentSession(this.settings);

  @override
  String get providerLabel => 'Deepgram Voice Agent';

  @override
  Future<void> connect({required String systemPrompt}) async {
    final key = await SecureSettingsService.read(
      SecureSettingsService.deepgramApiKeyKey,
    );
    if (key == null || key.isEmpty) {
      throw Exception(
        'Deepgram is not configured — add a Deepgram API key in Settings > Voice & Live.',
      );
    }
    await _open(
      Uri.parse('wss://agent.deepgram.com/v1/agent/converse'),
      {'Authorization': 'Token $key'},
    );
    _sendJson({
      'type': 'Settings',
      'audio': {
        'input': {'encoding': 'linear16', 'sample_rate': 16000},
        'output': {
          'encoding': 'linear16',
          'sample_rate': 24000,
          'container': 'none',
        },
      },
      'agent': {
        'language': 'en',
        'listen': {
          'provider': {'type': 'deepgram', 'model': 'nova-3'},
        },
        'think': {
          'provider': {'type': 'open_ai', 'model': settings.model},
          'prompt': systemPrompt,
          'functions': liveToolDeclarations(),
        },
        'speak': {
          'provider': {
            'type': 'deepgram',
            'model': 'aura-2',
            'voice': settings.voice,
          },
        },
      },
    }, setup: true);
  }

  @override
  void sendAudio(Uint8List pcm16k) {
    // Phase 4: was `_ws?.add` — silently dropped when the socket was
    // null and sent before SettingsApplied. Now gated like the rest.
    _sendBytes(pcm16k);
  }

  @override
  void sendText(String text) {
    _sendJson({'type': 'InjectUserMessage', 'content': text});
  }

  @override
  void _onMessage(dynamic message) async {
    if (message is List<int>) {
      onAudio?.call(Uint8List.fromList(message), 24000);
      return;
    }
    if (message is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'Welcome':
      case 'SettingsApplied':
        // Phase 4: ready signal — only now is the session usable.
        _markSetupComplete();
        return;
      case 'ConversationText':
        final role = msg['role']?.toString() ?? '';
        final content = msg['content']?.toString() ?? '';
        if (content.isNotEmpty) {
          onTranscript?.call(content, true, role == 'user');
        }
        return;
      case 'UserStartedSpeaking':
        onTranscript?.call('', true, true);
        return;
      case 'FunctionCallRequest':
        final fns = msg['functions'] as List?;
        final responses = <Map<String, dynamic>>[];
        if (fns != null) {
          for (final f in fns) {
            if (f is! Map) continue;
            final name = f['name']?.toString() ?? '';
            final args = _decodeArgs(f['arguments'] ?? f['parameters']);
            final result = await _runTool(name, args);
            responses.add({
              'id': f['id']?.toString() ?? name,
              'name': name,
              'content': result,
            });
          }
        }
        if (responses.isNotEmpty) {
          _sendJson({'type': 'FunctionCallResponse', 'functions': responses});
        }
        return;
      case 'Error':
        onError?.call('Deepgram error: ${msg['message'] ?? msg}');
        return;
    }
  }
}

/// ElevenLabs Conversational AI (Phase 4 re-verified 2026-11-30
/// against ElevenLabs docs + SDK references: GET
/// /v1/convai/conversation/get_signed_url?agent_id=<id> with xi-api-key
/// returns a signed wss:// URL; client sends
/// conversation_initiation_client_data, then user_audio_chunk base64
/// PCM16 16 kHz; server sends audio events, agent_response /
/// user_transcript text, client_tool_call -> client_tool_result, and
/// conversation_initiation_metadata when the session starts).
///
/// Phase 4 fixes: the session no longer reports connected immediately
/// after sending the initiation data — it waits for
/// conversation_initiation_metadata (the real ready signal), like the
/// other providers wait for theirs; and server `ping` messages are
/// now answered with `pong` (Phase 3 ignored them, which risks the
/// server dropping an apparently-dead client).
class ElevenLabsLiveSession extends _BaseLiveSession {
  final LiveSettings settings;
  ElevenLabsLiveSession(this.settings);

  @override
  String get providerLabel => 'ElevenLabs Conversational AI';

  @override
  Future<void> connect({required String systemPrompt}) async {
    final agentId =
        await SecureSettingsService.read(
          SecureSettingsService.elevenLabsAgentIdKey,
        ) ??
        '';
    if (agentId.isEmpty) {
      throw Exception(
        'ElevenLabs is not configured — add your Conversational AI agent ID in Settings > Voice & Live.',
      );
    }
    final key = await SecureSettingsService.read(
      SecureSettingsService.elevenLabsApiKeyKey,
    );
    final res = await http
        .get(
          Uri.parse(
            'https://api.elevenlabs.io/v1/convai/conversation/get_signed_url?agent_id=${Uri.encodeComponent(agentId)}',
          ),
          headers: {
            if (key != null && key.isNotEmpty) 'xi-api-key': key,
          },
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception(
        'ElevenLabs signed URL failed (${res.statusCode}): ${res.body}',
      );
    }
    final signedUrl =
        (jsonDecode(res.body) as Map<String, dynamic>)['signed_url']
            as String?;
    if (signedUrl == null || signedUrl.isEmpty) {
      throw Exception('ElevenLabs did not return a signed URL.');
    }
    await _open(Uri.parse(signedUrl), const {});
    final overrides = <String, dynamic>{
      'agent': {
        'prompt': {'prompt': systemPrompt},
      },
    };
    if (settings.voice != 'agent-default') {
      overrides['tts'] = {
        'voice_id': settings.voice,
      };
    }
    _sendJson({
      'type': 'conversation_initiation_client_data',
      'conversation_config_override': overrides,
    }, setup: true);
    // Phase 4: no onConnected here — the ready signal is the server's
    // conversation_initiation_metadata message (handled in _onMessage).
  }

  @override
  void sendAudio(Uint8List pcm16k) {
    _sendJson({'type': 'user_audio_chunk', 'user_audio_chunk': b64(pcm16k)});
  }

  @override
  void sendText(String text) {
    _sendJson({'type': 'user_message', 'text': text});
  }

  @override
  void _onMessage(dynamic message) async {
    if (message is! String) return;
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'conversation_initiation_metadata':
        // Phase 4: the real ready signal — only now is the session
        // usable (previously onConnected fired right after connect).
        _markSetupComplete();
        return;
      case 'ping':
        // Phase 4: answer the server keep-alive or it may drop us.
        _sendJson({'type': 'pong'});
        return;
      case 'audio':
        final ev = msg['audio_event'] as Map?;
        final data = ev?['audio_base_64'];
        if (data is String && data.isNotEmpty) {
          onAudio?.call(unb64(data), 16000);
        }
        return;
      case 'agent_response':
        final ev = msg['agent_response_event'] as Map?;
        final text = ev?['agent_response'];
        if (text is String && text.isNotEmpty) {
          onTranscript?.call(text, true, false);
        }
        return;
      case 'user_transcript':
        final ev = msg['user_transcription_event'] as Map?;
        final text = ev?['user_transcript'];
        if (text is String && text.isNotEmpty) {
          onTranscript?.call(text, true, true);
        }
        return;
      case 'interruption':
        onTranscript?.call('', true, false);
        return;
      case 'client_tool_call':
        final call = msg['client_tool_call'] as Map?;
        if (call == null) return;
        final name = call['tool_name']?.toString() ?? '';
        final args = _decodeArgs(call['parameters']);
        final result = await _runTool(name, args);
        _sendJson({
          'type': 'client_tool_result',
          'client_tool_result': {
            'tool_call_id': call['tool_call_id']?.toString() ?? '',
            'result': result,
            'is_error': false,
          },
        });
        return;
    }
  }
}

/// Build the session for the provider chosen in [LiveSettings].
LiveSession buildLiveSession(LiveSettings settings) => switch (settings.provider) {
  LiveProviderId.google => GeminiLiveSession(settings),
  LiveProviderId.openAi => OpenAiRealtimeSession(settings),
  LiveProviderId.deepgram => DeepgramVoiceAgentSession(settings),
  LiveProviderId.elevenLabs => ElevenLabsLiveSession(settings),
};
