import 'live_settings.dart';

/// Phase 3 — honest, self-healing live-connection errors.
///
/// Every live failure is classified into one plain-word kind so the UI
/// can say *what failed and why* instead of dumping a raw exception.
/// Pure functions — no Flutter, no storage — so they are unit-tested in
/// test/phase3_test.dart.
enum LiveErrorKind {
  /// No key / model / agent id at all — nothing to connect with.
  notConfigured,

  /// 401 / 403 / invalid-key — the key is wrong, revoked or for the
  /// wrong project. Never retried with another model: a bad key fails
  /// every model the same way.
  invalidKey,

  /// 404 / model-not-found — the model id does not exist on this
  /// endpoint. Self-heals: retry with the next verified model id.
  modelNotFound,

  /// 429 / quota / RESOURCE_EXHAUSTED — the account is out of quota or
  /// rate-limited. Back off; retrying immediately only makes it worse.
  quota,

  /// Socket / DNS / connection refused / timeout — the device or the
  /// provider's endpoint is unreachable. Retry with backoff.
  network,

  /// Microphone (or other OS) permission missing.
  permission,

  /// Anything else, quoted verbatim so nothing is swallowed.
  unknown,
}

/// Classify a failure from the exception / server message text.
/// Matching is deliberately loose: providers surface the same failure
/// as a WebSocketException, an HTTP status in a body, or a JSON error
/// object stringified by the session layer.
LiveErrorKind classifyLiveFailure(Object error, {String? serverMessage}) {
  final text =
      '${error.toString()} ${serverMessage ?? ''}'.toLowerCase();
  if (text.contains('not configured') ||
      text.contains('no api key') ||
      text.contains('no model selected') ||
      text.contains('agent id') && text.contains('not configured')) {
    return LiveErrorKind.notConfigured;
  }
  if (text.contains('model_not_found') ||
      text.contains('model not found') ||
      text.contains('not_found') && text.contains('model') ||
      text.contains('404')) {
    return LiveErrorKind.modelNotFound;
  }
  if (text.contains('401') ||
      text.contains('403') ||
      text.contains('invalid api key') ||
      text.contains('api_key_invalid') ||
      text.contains('api key not valid') ||
      text.contains('unauthenticated') ||
      text.contains('permission_denied') && text.contains('api key') ||
      text.contains('incorrect api key')) {
    return LiveErrorKind.invalidKey;
  }
  if (text.contains('429') ||
      text.contains('quota') ||
      text.contains('resource_exhausted') ||
      text.contains('rate limit') ||
      text.contains('rate_limit') ||
      text.contains('too many requests')) {
    return LiveErrorKind.quota;
  }
  if (text.contains('microphone permission') ||
      text.contains('permission denied') && text.contains('microphone') ||
      text.contains('mic permission')) {
    return LiveErrorKind.permission;
  }
  if (text.contains('socketexception') ||
      text.contains('failed host lookup') ||
      text.contains('connection refused') ||
      text.contains('connection reset') ||
      text.contains('network is unreachable') ||
      text.contains('timed out') ||
      text.contains('timeout') ||
      text.contains('websocketexception') ||
      text.contains('handshake')) {
    return LiveErrorKind.network;
  }
  return LiveErrorKind.unknown;
}

/// Plain-word explanation for a kind — what failed, why, and what the
/// user can do. Never claims success; never hides the raw detail
/// (appended by the caller when available).
String liveErrorExplanation(LiveErrorKind kind, LiveProviderId provider) {
  final label = provider.shortLabel;
  return switch (kind) {
    LiveErrorKind.notConfigured =>
      '$label is not set up yet — add the key/model in Settings > Voice & Live.',
    LiveErrorKind.invalidKey =>
      'The $label API key looks wrong (sign-in rejected it). Check the key in Settings > Voice & Live — it may be mistyped, revoked, or from the wrong project.',
    LiveErrorKind.modelNotFound =>
      'The model was not found on $label — that model id does not exist on this endpoint. Trying the next verified model automatically.',
    LiveErrorKind.quota =>
      'The $label account is out of quota or rate-limited. Wait a while or check billing/quota, then tap Retry.',
    LiveErrorKind.network =>
      'Could not reach $label — check the internet connection and try again.',
    LiveErrorKind.permission =>
      'Microphone permission is missing. Allow the microphone permission, then try again.',
    LiveErrorKind.unknown =>
      'The live connection failed for an unknown reason. Tap Retry — the full error is shown below.',
  };
}

/// Cheap key-format sanity check, used when auth fails: a key that does
/// not even look like the provider's format is almost certainly a
/// typo/paste error. This never sends the key anywhere and never logs
/// it — it only inspects length/prefix in memory.
String? keyFormatHint(LiveProviderId provider, String? key) {
  if (key == null || key.isEmpty) return 'No key is saved at all.';
  final k = key.trim();
  switch (provider) {
    case LiveProviderId.google:
      if (!k.startsWith('AIza') || k.length < 30) {
        return 'The Google key does not look like an AI Studio key — those start with "AIza" and are about 39 characters. Yours starts with "${k.length >= 4 ? k.substring(0, 4) : k}" and is ${k.length} characters.';
      }
    case LiveProviderId.openAi:
      if (!k.startsWith('sk-') || k.length < 20) {
        return 'The OpenAI key does not look right — those start with "sk-" and are long. Yours is ${k.length} characters.';
      }
    case LiveProviderId.deepgram:
      if (k.length < 32) {
        return 'The Deepgram key looks too short (${k.length} characters) — check it was pasted in full.';
      }
    case LiveProviderId.elevenLabs:
      return null; // Agent id is the credential; format varies.
  }
  return null;
}

/// Structured result of a live connection test — the UI renders
/// [message] plus a Retry button when [success] is false. The raw
/// [detail] is kept for the user to read; nothing is swallowed.
class LiveTestResult {
  final bool success;
  final String message;
  final LiveErrorKind kind;

  /// Models actually tried, in order. Empty when the test never got
  /// as far as connecting (e.g. not configured).
  final List<String> attemptedModels;

  /// The model the session finally connected with, if it switched
  /// away from the configured one (model-not-found self-heal).
  final String? switchedToModel;

  /// How many connect attempts were made (max 3).
  final int attempts;

  /// Raw error detail, if any — shown under the plain-word message.
  final String? detail;

  const LiveTestResult({
    required this.success,
    required this.message,
    required this.kind,
    this.attemptedModels = const [],
    this.switchedToModel,
    this.attempts = 0,
    this.detail,
  });
}
