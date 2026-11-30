import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';

/// One live-voice session: mic PCM in, model audio + transcripts + tool
/// calls out. Every provider implements this same interface (Phase 2).
///
/// Audio contract: input PCM16 mono 16 kHz, output PCM16 mono 24 kHz
/// (Gemini/OpenAI/Deepgram/ElevenLabs all speak 24 kHz on the wire;
/// Deepgram agent audio is 16 kHz — providers normalise in [onAudio]).
abstract class LiveSession {
  String get providerLabel;

  /// True only once the provider has confirmed the session is ready
  /// (Phase 4: socket-open alone is NOT connected — audio sent before
  /// the ready signal is queued by the session until it arrives).
  bool get isConnected;

  /// Partial + final transcripts from the user (input) and the model.
  void Function(String text, bool isFinal, bool isUser)? onTranscript;

  /// Raw model audio, PCM16 mono, [sampleRateHz] (16k or 24k).
  void Function(Uint8List pcm, int sampleRateHz)? onAudio;

  /// The live model wants the assistant to run a tool/action.
  /// [name] is the tool name, [arguments] its JSON arguments.
  /// Return the result string to send back to the model.
  Future<String> Function(String name, Map<String, dynamic> arguments)?
  onToolCall;

  void Function(String message)? onError;
  void Function()? onConnected;
  void Function()? onDisconnected;

  /// Connect with [systemPrompt] injected (never optional — the prompt
  /// goes into EVERY live call). Throws if not configured.
  Future<void> connect({required String systemPrompt});

  /// Send one mic chunk (PCM16 mono 16 kHz).
  void sendAudio(Uint8List pcm16k);

  /// Send plain text into the session (relay mode / typed input).
  void sendText(String text);

  /// Interrupt model playback immediately (barge-in).
  void interrupt();

  Future<void> disconnect();
}

/// Wraps raw PCM16 mono into a minimal WAV byte buffer so [AudioPlayer]
/// (which cannot play raw PCM) can play it. No new dependency, no bloat.
Uint8List pcmToWav(Uint8List pcm, int sampleRateHz) {
  final dataLen = pcm.length;
  final out = BytesBuilder();
  void ascii(String s) => out.add(asciiBytes(s));
  void u32(int v) => out.add(
    Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little),
  );
  void u16(int v) => out.add(
    Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.little),
  );
  ascii('RIFF');
  u32(36 + dataLen);
  ascii('WAVE');
  ascii('fmt ');
  u32(16);
  u16(1); // PCM
  u16(1); // mono
  u32(sampleRateHz);
  u32(sampleRateHz * 2);
  u16(2); // block align
  u16(16); // bits
  ascii('data');
  u32(dataLen);
  out.add(pcm);
  return out.toBytes();
}

List<int> asciiBytes(String s) => s.codeUnits;

/// Plays streamed PCM16 chunks with low latency: chunks are accumulated
/// to ~240 ms, wrapped as WAV and played back-to-back on one AudioPlayer.
/// Barge-in = [stop] drops the queue and the current chunk.
class PcmPlayer {
  final AudioPlayer _player = AudioPlayer();
  final List<Uint8List> _queue = [];
  int _sampleRateHz = 24000;
  bool _playing = false;
  bool _stopped = true;
  Completer<void>? _drained;

  /// ~240 ms of 24 kHz PCM16 = 11520 bytes; ~240 ms of 16 kHz = 7680.
  int get _chunkTargetBytes => _sampleRateHz == 16000 ? 7680 : 11520;

  void add(Uint8List pcm, int sampleRateHz) {
    if (_stopped) return;
    _sampleRateHz = sampleRateHz;
    _queue.add(pcm);
    _maybePlay();
  }

  void start() {
    _stopped = false;
    _drained = Completer<void>();
  }

  Future<void> _maybePlay() async {
    if (_playing || _stopped) return;
    var bytes = 0;
    final parts = <Uint8List>[];
    while (_queue.isNotEmpty && bytes < _chunkTargetBytes) {
      final p = _queue.removeAt(0);
      parts.add(p);
      bytes += p.length;
    }
    if (parts.isEmpty) return;
    _playing = true;
    final joined = Uint8List(bytes);
    var off = 0;
    for (final p in parts) {
      joined.setRange(off, off + p.length, p);
      off += p.length;
    }
    try {
      final done = Completer<void>();
      late final StreamSubscription<void> sub;
      sub = _player.onPlayerComplete.listen((_) {
        if (!done.isCompleted) done.complete();
      });
      await _player.play(BytesSource(pcmToWav(joined, _sampleRateHz)));
      await done.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () {},
      );
      await sub.cancel();
    } catch (_) {
      // A dropped chunk must not kill the session.
    } finally {
      _playing = false;
      if (!_stopped) _maybePlay();
      if (_stopped && _queue.isEmpty && _drained != null && !_drained!.isCompleted) {
        _drained!.complete();
      }
    }
  }

  /// Barge-in: stop playback now and drop queued audio.
  Future<void> stop() async {
    _stopped = true;
    _queue.clear();
    try {
      await _player.stop();
    } catch (_) {}
    _playing = false;
    if (_drained != null && !_drained!.isCompleted) _drained!.complete();
  }

  Future<void> dispose() async {
    await stop();
    await _player.dispose();
  }
}

/// Base64 helpers shared by providers.
String b64(Uint8List bytes) => base64Encode(bytes);
Uint8List unb64(String s) => base64Decode(s);
