import 'package:flutter/foundation.dart';

/// Avatar animation states (Phase 1 item (d)).
enum AvatarState { idle, listening, thinking, working, speaking }

/// Single source of truth for the avatar state; home, overlay and the
/// voice/TTS writers update it, widgets listen. UI-only, no network.
class AvatarStateService {
  AvatarStateService._();
  static final AvatarStateService instance = AvatarStateService._();

  final ValueNotifier<AvatarState> state = ValueNotifier(AvatarState.idle);

  /// 0..1 progress for the `working` state (current plan step / maxSteps).
  final ValueNotifier<double> progress = ValueNotifier(0);

  /// Short status line shown under the avatar ("Listening…", "Step 2 of 5").
  final ValueNotifier<String> statusText = ValueNotifier('');

  void set(AvatarState s, {String? status, double? progressValue}) {
    state.value = s;
    if (status != null) statusText.value = status;
    if (progressValue != null) progress.value = progressValue;
  }

  void idle() => set(AvatarState.idle, status: '', progressValue: 0);
}
