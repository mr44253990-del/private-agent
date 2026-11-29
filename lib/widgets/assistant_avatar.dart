import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/avatar_state_service.dart';

/// Built-in cute avatar faces (Phase 1 item (d) §6.3).
enum AvatarStyle { classic, cat, robot, blob }

extension AvatarStyleLabel on AvatarStyle {
  String get label => switch (this) {
    AvatarStyle.classic => 'Classic',
    AvatarStyle.cat => 'Cat',
    AvatarStyle.robot => 'Robot',
    AvatarStyle.blob => 'Blob',
  };
  static AvatarStyle fromId(String? id) =>
      AvatarStyle.values.firstWhere((s) => s.name == id, orElse: () => AvatarStyle.classic);
}

/// Cute animated assistant avatar. Pure Flutter animation — no Rive/Lottie
/// asset pipeline, so the APK stays small. States:
/// idle (gentle bob + blink), listening (pulse ring), thinking (orbit dot),
/// working (bounce + progress ring), speaking (mouth opens/closes).
class AssistantAvatar extends StatefulWidget {
  final AvatarState state;
  final double size;
  final double progress;
  final VoidCallback? onTap;
  final AvatarStyle style;
  final Color accent;
  final String? customImagePath;

  const AssistantAvatar({
    super.key,
    required this.state,
    this.size = 72,
    this.progress = 0,
    this.onTap,
    this.style = AvatarStyle.classic,
    this.accent = const Color(0xFF4F46E5),
    this.customImagePath,
  });

  @override
  State<AssistantAvatar> createState() => _AssistantAvatarState();
}

class _AssistantAvatarState extends State<AssistantAvatar>
    with TickerProviderStateMixin {
  late final AnimationController _bob;
  late final AnimationController _blink;
  late final AnimationController _pulse;
  late final AnimationController _mouth;
  late final AnimationController _orbit;

  @override
  void initState() {
    super.initState();
    _bob = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);
    _blink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _mouth = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )..repeat(reverse: true);
    _orbit = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
    _scheduleBlink();
  }

  void _scheduleBlink() {
    Future.delayed(const Duration(seconds: 4), () {
      if (!mounted) return;
      _blink.forward().then((_) => _blink.reverse());
      _scheduleBlink();
    });
  }

  @override
  void dispose() {
    _bob.dispose();
    _blink.dispose();
    _pulse.dispose();
    _mouth.dispose();
    _orbit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final face = _FacePainter(
      style: widget.style,
      accent: widget.accent,
      blink: _blink,
      mouthOpen: widget.state == AvatarState.speaking ? _mouth : null,
      thinking: widget.state == AvatarState.thinking,
      orbit: _orbit,
    );
    Widget core = SizedBox(
      width: s,
      height: s,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.state == AvatarState.listening)
            AnimatedBuilder(
              animation: _pulse,
              builder: (_, __) => Container(
                width: s * (1.05 + 0.12 * _pulse.value),
                height: s * (1.05 + 0.12 * _pulse.value),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.accent.withOpacity(0.6 - 0.3 * _pulse.value),
                    width: 3,
                  ),
                ),
              ),
            ),
          if (widget.state == AvatarState.working)
            SizedBox(
              width: s + 8,
              height: s + 8,
              child: CircularProgressIndicator(
                value: widget.progress > 0 ? widget.progress : null,
                strokeWidth: 3,
                color: widget.accent,
                backgroundColor: widget.accent.withOpacity(0.15),
              ),
            ),
          AnimatedBuilder(
            animation: _bob,
            builder: (_, child) {
              final bobbing = widget.state == AvatarState.working
                  ? math.sin(_bob.value * math.pi * 4) * 2.5
                  : math.sin(_bob.value * math.pi) * 2.0;
              return Transform.translate(
                offset: Offset(0, bobbing),
                child: child,
              );
            },
            child: Container(
              width: s,
              height: s,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(widget.accent, Colors.white, 0.55)!,
                    widget.accent,
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: widget.accent.withOpacity(0.35),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: widget.customImagePath != null &&
                      File(widget.customImagePath!).existsSync()
                  ? ClipOval(
                      child: Image.file(
                        File(widget.customImagePath!),
                        fit: BoxFit.cover,
                      ),
                    )
                  : CustomPaint(painter: face, size: Size(s, s)),
            ),
          ),
        ],
      ),
    );
    if (widget.onTap != null) {
      core = GestureDetector(onTap: widget.onTap, child: core);
    }
    return core;
  }
}

class _FacePainter extends CustomPainter {
  final AvatarStyle style;
  final Color accent;
  final Animation<double> blink;
  final Animation<double>? mouthOpen;
  final bool thinking;
  final Animation<double> orbit;

  _FacePainter({
    required this.style,
    required this.accent,
    required this.blink,
    required this.mouthOpen,
    required this.thinking,
    required this.orbit,
  }) : super(repaint: Listenable.merge([blink, orbit, if (mouthOpen != null) mouthOpen!]));

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final eyeY = w * 0.42;
    final eyeDx = w * 0.17;
    final eyeR = w * 0.075;
    final dark = Paint()..color = const Color(0xFF1E293B);
    final white = Paint()..color = Colors.white;
    final pink = Paint()..color = const Color(0xFFF9A8D4).withOpacity(0.85);

    // Cat ears.
    if (style == AvatarStyle.cat) {
      final ear = Paint()..color = accent;
      canvas.drawPath(_triangle(Offset(w * 0.18, w * 0.28), w * 0.16), ear);
      canvas.drawPath(_triangle(Offset(w * 0.82, w * 0.28), w * 0.16), ear);
    }

    // Eyes (blink squashes them).
    final blinkScale = 1.0 - 0.85 * blink.value;
    for (final dx in [-eyeDx, eyeDx]) {
      final cx = w / 2 + dx;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, eyeY),
          width: eyeR * 2,
          height: eyeR * 2 * blinkScale,
        ),
        dark,
      );
      if (blinkScale > 0.5) {
        canvas.drawCircle(
          Offset(cx + eyeR * 0.3, eyeY - eyeR * 0.35),
          eyeR * 0.32,
          white,
        );
      }
    }

    // Robot antenna.
    if (style == AvatarStyle.robot) {
      final line = Paint()
        ..color = const Color(0xFF1E293B)
        ..strokeWidth = w * 0.02;
      canvas.drawLine(Offset(w / 2, w * 0.10), Offset(w / 2, w * 0.20), line);
      canvas.drawCircle(Offset(w / 2, w * 0.09), w * 0.035, Paint()..color = Colors.amber);
    }

    // Blush.
    canvas.drawCircle(Offset(w * 0.24, w * 0.56), w * 0.055, pink);
    canvas.drawCircle(Offset(w * 0.76, w * 0.56), w * 0.055, pink);

    // Mouth: open/close while speaking, smile otherwise.
    final mouthY = w * 0.62;
    if (mouthOpen != null) {
      final open = 0.15 + 0.85 * mouthOpen!.value;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(w / 2, mouthY),
          width: w * 0.16,
          height: w * 0.10 * open + w * 0.02,
        ),
        Paint()..color = const Color(0xFF7C2D12),
      );
    } else {
      final smile = Paint()
        ..color = const Color(0xFF1E293B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.025
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCenter(center: Offset(w / 2, mouthY), width: w * 0.22, height: w * 0.14),
        0.15 * math.pi,
        0.7 * math.pi,
        false,
        smile,
      );
    }

    // Thinking: small orbit dot circling the face.
    if (thinking) {
      final a = orbit.value * 2 * math.pi;
      final ox = w / 2 + math.cos(a) * w * 0.52;
      final oy = w / 2 + math.sin(a) * w * 0.52;
      canvas.drawCircle(Offset(ox, oy), w * 0.035, Paint()..color = Colors.white);
    }
  }

  Path _triangle(Offset tip, double s) {
    return Path()
      ..moveTo(tip.dx, tip.dy - s)
      ..lineTo(tip.dx - s * 0.7, tip.dy + s * 0.5)
      ..lineTo(tip.dx + s * 0.7, tip.dy + s * 0.5)
      ..close();
  }

  @override
  bool shouldRepaint(covariant _FacePainter old) =>
      old.style != style || old.accent != accent || old.thinking != thinking;
}

/// Convenience widget that listens to [AvatarStateService] and shows the
/// avatar with its live state (used on Home and in Settings preview).
class LiveAssistantAvatar extends StatelessWidget {
  final double size;
  final VoidCallback? onTap;
  final AvatarStyle style;
  final Color accent;
  final String? customImagePath;

  const LiveAssistantAvatar({
    super.key,
    this.size = 72,
    this.onTap,
    this.style = AvatarStyle.classic,
    this.accent = const Color(0xFF4F46E5),
    this.customImagePath,
  });

  @override
  Widget build(BuildContext context) {
    final svc = AvatarStateService.instance;
    return ValueListenableBuilder<AvatarState>(
      valueListenable: svc.state,
      builder: (_, state, __) => ValueListenableBuilder<double>(
        valueListenable: svc.progress,
        builder: (_, progress, __) => AssistantAvatar(
          state: state,
          size: size,
          progress: progress,
          onTap: onTap,
          style: style,
          accent: accent,
          customImagePath: customImagePath,
        ),
      ),
    );
  }
}
