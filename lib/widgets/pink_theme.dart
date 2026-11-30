import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Phase 5 — "Dynamic Lucid" pink liquid-glass theme (reference picture
/// `~/workspace/user/files/1000110715_1_2q58.png`: black background,
/// hot-pink/magenta neon, glassy translucent cards, pink glows).
///
/// Everything pink in the home lives off these constants so the theme
/// stays consistent; cyan is kept ONLY for the assistant side of the
/// live-voice glow (item 7: user = pink, assistant = cyan/purple).
class PinkTheme {
  static const Color pink = Color(0xFFEC4899);
  static const Color hotPink = Color(0xFFFF2E93);
  static const Color lightPink = Color(0xFFF472B6);
  static const Color palePink = Color(0xFFF9A8D4);
  static const Color deepPink = Color(0xFFDB2777);
  static const Color magenta = Color(0xFFD946EF);
  static const Color assistantCyan = Color(0xFF22D3EE);
  static const Color assistantPurple = Color(0xFFA78BFA);
  static const Color bg = Color(0xFF07030C);
  static const Color cardDark = Color(0xFF1A0B18);
  static const Color cardDark2 = Color(0xFF241028);

  static const LinearGradient pinkGradient = LinearGradient(
    colors: [Color(0xFFF472B6), Color(0xFFEC4899), Color(0xFFDB2777)],
  );
  static const LinearGradient pinkTextGradient = LinearGradient(
    colors: [Color(0xFFF9A8D4), Color(0xFFEC4899)],
  );

  /// Glassy translucent card decoration (liquid-glass look).
  static BoxDecoration glass({
    Color border = pink,
    double borderOpacity = 0.35,
    double radius = 22,
    double glowOpacity = 0.25,
  }) =>
      BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: border.withOpacity(borderOpacity),
        ),
        boxShadow: [
          BoxShadow(
            color: pink.withOpacity(glowOpacity),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      );
}

/// Who is speaking in a live session — drives the glow colour (item 7).
enum LiveSpeaker { none, user, assistant }

/// Phase 5 item 7 — cute centre live-voice animation: a pulsing glow
/// ring around [child]. Pink while the USER speaks, cyan/purple while
/// the ASSISTANT speaks, dim pink idle. The transcript text is shown
/// below by the caller.
class VoiceGlow extends StatefulWidget {
  final Widget child;
  final LiveSpeaker speaker;
  final bool active;
  final double size;

  const VoiceGlow({
    super.key,
    required this.child,
    this.speaker = LiveSpeaker.none,
    this.active = false,
    this.size = 200,
  });

  @override
  State<VoiceGlow> createState() => _VoiceGlowState();
}

class _VoiceGlowState extends State<VoiceGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Color get _glowColor => switch (widget.speaker) {
        LiveSpeaker.user => PinkTheme.hotPink,
        LiveSpeaker.assistant => PinkTheme.assistantCyan,
        LiveSpeaker.none => PinkTheme.pink,
      };

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulse,
      builder: (_, child) {
        final t = widget.active ? 0.55 + 0.45 * _pulse.value : 0.35;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: _glowColor.withOpacity(0.35 * t + 0.15),
                blurRadius: 28 + 26 * _pulse.value * (widget.active ? 1 : 0.4),
                spreadRadius: 2 + 8 * _pulse.value * (widget.active ? 1 : 0.3),
              ),
            ],
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// Phase 5 item 4 — a beautiful action status card. NEVER raw JSON/code:
/// the chat shows a slim "doing X…" progress card while an action runs,
/// then a clean "✓ Done — <what happened>" (or "✗ Couldn't — <reason>")
/// result card. Raw JSON/code goes only to logs/debug.
class ActionStatusCard extends StatelessWidget {
  final String label;
  final bool done;
  final bool success;
  final String? detail;

  const ActionStatusCard({
    super.key,
    required this.label,
    this.done = false,
    this.success = true,
    this.detail,
  });

  @override
  Widget build(BuildContext context) {
    final color = !done
        ? PinkTheme.lightPink
        : (success ? Colors.green : Colors.redAccent);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withOpacity(0.45)),
        boxShadow: [
          BoxShadow(
            color: color.withOpacity(0.22),
            blurRadius: 14,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          if (!done)
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            )
          else
            Icon(
              success
                  ? Icons.check_circle_rounded
                  : Icons.error_rounded,
              size: 18,
              color: color,
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  done
                      ? (success ? 'Done — $label' : "Couldn't — $label")
                      : 'Doing $label…',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                if (detail != null && detail!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      detail!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFFCBD5E1),
                        height: 1.35,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Phase 5 item 4 — strip anything that looks like raw JSON/code from a
/// chat-visible string. Returns a short human sentence instead.
/// Pure function, unit-tested in test/phase5_test.dart.
String friendlyActionText(String? raw, {String fallback = 'Done.'}) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return fallback;
  // Raw action JSON / code fences must never reach the chat.
  if (text.startsWith('{') || text.startsWith('[') || text.startsWith('```')) {
    return fallback;
  }
  // A JSON object embedded in a sentence: cut everything from the brace.
  final brace = text.indexOf('{');
  if (brace > 0) {
    final head = text.substring(0, brace).trim();
    if (head.isNotEmpty) return head;
    return fallback;
  }
  if (text.length > 220) return '${text.substring(0, 217)}…';
  return text;
}

/// Human label for an action id, e.g. `open_app` -> `Opening app`.
String friendlyActionLabel(String action, Map<String, dynamic> params) {
  final name = params['app_name'] as String? ??
      params['url'] as String? ??
      params['contact_name'] as String? ??
      params['phone_number'] as String? ??
      params['goal'] as String? ??
      '';
  final verb = switch (action) {
    'open_app' => 'Opening',
    'launch_package' => 'Opening',
    'open_url' || 'open_browser' => 'Opening',
    'make_call' => 'Calling',
    'send_sms' => 'Messaging',
    'search_contact' => 'Looking up',
    'set_alarm' => 'Setting alarm',
    'set_timer' => 'Setting timer',
    'set_volume' => 'Setting volume',
    'set_brightness' => 'Setting brightness',
    'send_email' => 'Sending email',
    'read_screen' => 'Reading the screen',
    'click_element' => 'Tapping',
    'type_on_screen' => 'Typing',
    'scroll_screen' => 'Scrolling',
    'press_back' => 'Going back',
    'execute_task' => 'Working on',
    _ => 'Doing',
  };
  return name.isEmpty ? verb : '$verb $name';
}

/// Phase 5 item 10 — smarter, context-aware suggestions.
/// Time of day + recent tasks + live state; always includes the
/// picture's three pills (YouTube cats, Call Mom, Fun with AI).
/// Pure function, unit-tested.
List<({IconData icon, Color color, String label, String command})>
    smartSuggestions({
  required DateTime now,
  required List<Map<String, dynamic>> recentTasks,
  required bool liveActive,
}) {
  final hour = now.hour;
  final out = <({IconData icon, Color color, String label, String command})>[
    (
      icon: Icons.smart_display_rounded,
      color: Colors.redAccent,
      label: 'Open YouTube\nand search for cats',
      command: 'Open YouTube and search for cats',
    ),
    (
      icon: Icons.call_rounded,
      color: Colors.blueAccent,
      label: 'Call Mom',
      command: 'Call Mom',
    ),
    (
      icon: Icons.pets_rounded,
      color: PinkTheme.lightPink,
      label: 'Fun with AI',
      command: 'Tell me something fun',
    ),
  ];
  if (hour >= 5 && hour < 12) {
    out.add((
      icon: Icons.wb_sunny_rounded,
      color: Colors.amber,
      label: 'Good morning\nbriefing',
      command: 'Give me a morning briefing',
    ));
  } else if (hour >= 17 && hour < 22) {
    out.add((
      icon: Icons.nightlight_rounded,
      color: PinkTheme.assistantPurple,
      label: 'Evening\nwind-down',
      command: 'Help me wind down for the evening',
    ));
  } else if (hour >= 22 || hour < 5) {
    out.add((
      icon: Icons.bedtime_rounded,
      color: PinkTheme.assistantPurple,
      label: 'Set an alarm\nfor tomorrow',
      command: 'Set an alarm for 7 AM',
    ));
  }
  if (liveActive) {
    out.add((
      icon: Icons.graphic_eq_rounded,
      color: PinkTheme.assistantCyan,
      label: 'Keep talking\n— I\'m live',
      command: 'Keep talking with me',
    ));
  }
  // One repeat of the most recent task, so a half-finished job is one tap away.
  if (recentTasks.isNotEmpty) {
    final goal = (recentTasks.first['goal'] as String?) ?? '';
    if (goal.isNotEmpty) {
      out.add((
        icon: Icons.history_rounded,
        color: Colors.green,
        label: goal.length > 26 ? '${goal.substring(0, 23)}…' : goal,
        command: goal,
      ));
    }
  }
  return out;
}

/// Shimmering pink glow used behind the centre robot (item 1: more
/// dynamic — animated glow, floating tiles, orbit rings, live shimmer).
class PinkShimmerGlow extends StatefulWidget {
  final double size;
  const PinkShimmerGlow({super.key, this.size = 320});

  @override
  State<PinkShimmerGlow> createState() => _PinkShimmerGlowState();
}

class _PinkShimmerGlowState extends State<PinkShimmerGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              PinkTheme.hotPink.withOpacity(0.22 + 0.10 * math.sin(_c.value * math.pi)),
              PinkTheme.pink.withOpacity(0.08),
              Colors.transparent,
            ],
          ),
        ),
      ),
    );
  }
}
