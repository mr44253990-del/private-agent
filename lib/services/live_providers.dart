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
  bool _connected = false;

  @override
  String get providerLabel;
  @override
  bool get isConnected => _connected && _ws != null;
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

  void _sendJson(Map<String, dynamic> msg) {
    _ws?.add(jsonEncode(msg));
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
    await _sub?.cancel();
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    onDisconnected?.call();
  }
}

/// Google Gemini Live API (AI Studio key path, verified 2026-11-30,
/// Phase 3 re-verified against ai.google.dev + docs.cloud.google.com).
///
/// wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.
/// v1beta.GenerativeService.BidiGenerateContent, header x-goog-api-key.
/// Default model gemini-3.8-live (GA 2026-09-15; default Live API model).
/// Setup: model "models/<id>", generationConfig.responseModalities
/// ["AUDIO"], speechConfig prebuilt voice, input/output transcription on,
/// realtimeInputConfig automaticActivityDetection (server VAD — 3.8 Live
/// has VAD / affective dialogue / proactive audio on by default; the
/// explicit config keeps 2.5-fallback models behaving the same).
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
    await _open(
      Uri.parse(
        'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent',
      ),
      {'x-goog-api-key': key},
    );
    _sendJson({
      'setup': {
        'model': 'models/${settings.model}',
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {
            'voiceConfig': {
              'prebuiltVoiceConfig': {'voiceName': settings.voice},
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
            'startOfSpeechSensitivity': 'HIGH',
            'endOfSpeechSensitivity': 'HIGH',
            'prefixPaddingMs': 20,
            'silenceDurationMs': 500,
          },
        },
        'inputAudioTranscription': {},
        'outputAudioTranscription': {},
      },
    });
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
      onConnected?.call();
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
            _sendJson({
              'toolResponse': {
                'functionResponses': [
                  {
                    'name': name,
                    'response': {'result': result},
                  },
                ],
              },
            });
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
          responses.add({
            'id': c['id']?.toString() ?? name,
            'name': name,
            'response': {'result': result},
          });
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
      onError?.call('Gemini Live error: ${msg['error']}');
    }
  }
}

/// OpenAI Realtime API, GA (beta removed 2026-05-12, verified 2026-11-30).
///
/// wss://api.openai.com/v1/realtime?model=<id>, Authorization: Bearer.
/// session.update uses output_modalities ["audio"], audio.input/output
/// format audio/pcm 24 kHz. Mic audio is upsampled 16 kHz -> 24 kHz by
/// the controller before [sendAudio]. Audio out:
/// response.audio.delta (base64 PCM16 24 kHz).
/// Function calls: response.function_call_arguments.done ->
/// conversation.item.create (function_call_output) + response.create.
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
    });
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
        onConnected?.call();
        return;
      case 'response.audio.delta':
        final delta = msg['delta'];
        if (delta is String && delta.isNotEmpty) {
          onAudio?.call(unb64(delta), 24000);
        }
        return;
      case 'response.audio_transcript.delta':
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

/// Deepgram Voice Agent API (verified 2026-11-30, re-verified Phase 3
/// 2026-11-30 against developers.deepgram.com voice-agent guides:
/// listen nova-3, think gpt-4o-mini, speak aura-2-<voice>-en).
///
/// wss://agent.deepgram.com/v1/agent/converse, Authorization: Token <key>.
/// First message is a Settings JSON (listen nova-3, think = chosen LLM,
/// speak aura-2 voice). Mic audio is raw binary PCM16 16 kHz; agent audio
/// arrives as binary PCM16 (output sample rate configured 24 kHz).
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
    });
  }

  @override
  void sendAudio(Uint8List pcm16k) {
    _ws?.add(pcm16k);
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
        onConnected?.call();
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

/// ElevenLabs Conversational AI (verified in Phase 2, 2026-11-30;
/// NOT re-checked in Phase 3 — endpoint unchanged in code).
///
/// GET https://api.elevenlabs.io/v1/convai/conversation/get_signed_url
/// ?agent_id=<id> (xi-api-key when set) returns a signed wss:// URL.
/// Client sends conversation_initiation_client_data (system prompt
/// override) then user_audio_chunk base64 PCM16 16 kHz. Server sends
/// audio events (base64 PCM16), agent_response / user_transcript text,
/// and client_tool_call -> client_tool_result.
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
    });
    onConnected?.call();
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
