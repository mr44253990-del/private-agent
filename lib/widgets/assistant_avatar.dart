import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/avatar_state_service.dart';

/// Built-in cute avatar faces (Phase 1 item (d) §6.3).
///
/// Phase 3: the default is [AvatarStyle.robot] — a SLIM, elegant robot
/// (narrow rounded head, dark face-screen, cyan happy eyes, little
/// antenna, small body with a star). The old big fat circle is gone:
/// the user said the avatar looked fat ("মোটা যে বাবুল"). [AvatarStyle.blob]
/// keeps the old round face for anyone who explicitly picks it.
enum AvatarStyle { classic, cat, robot, blob }

extension AvatarStyleLabel on AvatarStyle {
  String get label => switch (this) {
    AvatarStyle.classic => 'Classic',
    AvatarStyle.cat => 'Cat',
    AvatarStyle.robot => 'Robot',
    AvatarStyle.blob => 'Blob',
  };
  static AvatarStyle fromId(String? id) =>
      AvatarStyle.values.firstWhere((s) => s.name == id, orElse: () => AvatarStyle.robot);
}

/// Cute animated assistant avatar. Pure Flutter animation — no Rive/Lottie
/// asset pipeline, so the APK stays small. States:
/// idle (gentle bob + blink), listening (pulse ring), thinking (orbit dot),
/// working (bounce + progress ring), speaking (mouth opens/closes).
///
/// Phase 3 redesign: slim proportions (head ~0.68× wide, small body),
/// soft glow halo, gentle idle animation — cute and premium, never a
/// big fat circle.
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
    this.style = AvatarStyle.robot,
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
    final face = _SlimRobotPainter(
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
                width: s * (0.94 + 0.08 * _pulse.value),
                height: s * (0.94 + 0.08 * _pulse.value),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(s * 0.32),
                  border: Border.all(
                    color: widget.accent.withOpacity(0.6 - 0.3 * _pulse.value),
                    width: 2.5,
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
            child: widget.customImagePath != null &&
                    File(widget.customImagePath!).existsSync()
                ? ClipOval(
                    child: Image.file(
                      File(widget.customImagePath!),
                      width: s,
                      height: s,
                      fit: BoxFit.cover,
                    ),
                  )
                : CustomPaint(painter: face, size: Size(s, s)),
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

/// Slim cute robot: narrow rounded head with a dark face-screen, cyan
/// happy-arc eyes and smile, thin antenna, small side ears, a little
/// body with a star. [AvatarStyle.blob] draws the old round face.
class _SlimRobotPainter extends CustomPainter {
  final AvatarStyle style;
  final Color accent;
  final Animation<double> blink;
  final Animation<double>? mouthOpen;
  final bool thinking;
  final Animation<double> orbit;

  _SlimRobotPainter({
    required this.style,
    required this.accent,
    required this.blink,
    required this.mouthOpen,
    required this.thinking,
    required this.orbit,
  }) : super(repaint: Listenable.merge([blink, orbit, if (mouthOpen != null) mouthOpen]));

  @override
  void paint(Canvas canvas, Size size) {
    if (style == AvatarStyle.blob) {
      _paintBlob(canvas, size);
      return;
    }
    final w = size.width;
    final cyan = Paint()
      ..color = const Color(0xFF22D3EE)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.032
      ..strokeCap = StrokeCap.round;
    final darkScreen = Paint()..color = const Color(0xFF0F172A);
    final pink = Paint()..color = const Color(0xFFF9A8D4).withOpacity(0.8);

    // Soft glow halo behind the robot.
    canvas.drawCircle(
      Offset(w / 2, w * 0.48),
      w * 0.46,
      Paint()..color = accent.withOpacity(0.12),
    );
    canvas.drawCircle(
      Offset(w / 2, w * 0.48),
      w * 0.36,
      Paint()..color = accent.withOpacity(0.10),
    );

    // Cat ears (on top of the slim head).
    if (style == AvatarStyle.cat) {
      final ear = Paint()..color = accent;
      canvas.drawPath(_triangle(Offset(w * 0.26, w * 0.20), w * 0.13), ear);
      canvas.drawPath(_triangle(Offset(w * 0.74, w * 0.20), w * 0.13), ear);
    }

    // Antenna (robot + classic).
    if (style != AvatarStyle.cat) {
      final line = Paint()
        ..color = accent
        ..strokeWidth = w * 0.018
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(w / 2, w * 0.20), Offset(w / 2, w * 0.10), line);
      canvas.drawCircle(
        Offset(w / 2, w * 0.085),
        w * 0.032,
        Paint()..color = Colors.amber,
      );
      canvas.drawCircle(
        Offset(w / 2, w * 0.085),
        w * 0.055,
        Paint()..color = Colors.amber.withOpacity(0.25),
      );
    }

    // Side ears (robot only) — small discs on the head sides.
    if (style == AvatarStyle.robot) {
      final earPaint = Paint()
        ..color = Color.lerp(accent, Colors.white, 0.35)!;
      canvas.drawCircle(Offset(w * 0.135, w * 0.41), w * 0.042, earPaint);
      canvas.drawCircle(Offset(w * 0.865, w * 0.41), w * 0.042, earPaint);
      canvas.drawCircle(
        Offset(w * 0.135, w * 0.41),
        w * 0.018,
        Paint()..color = const Color(0xFF22D3EE),
      );
      canvas.drawCircle(
        Offset(w * 0.865, w * 0.41),
        w * 0.018,
        Paint()..color = const Color(0xFF22D3EE),
      );
    }

    // Head: slim rounded rectangle (0.68w wide), silver-to-accent gradient.
    final headRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.16, w * 0.20, w * 0.68, w * 0.44),
      Radius.circular(w * 0.17),
    );
    canvas.drawRRect(
      headRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(accent, Colors.white, 0.72)!,
            Color.lerp(accent, Colors.white, 0.35)!,
          ],
        ).createShader(headRect.outerRect),
    );
    canvas.drawRRect(
      headRect,
      Paint()
        ..color = accent.withOpacity(0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.014,
    );

    // Face screen: dark inset panel.
    final screenRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.21, w * 0.245, w * 0.58, w * 0.35),
      Radius.circular(w * 0.12),
    );
    canvas.drawRRect(screenRect, darkScreen);

    // Happy eyes: two cyan upward arcs (blink squashes them).
    final blinkScale = 1.0 - 0.8 * blink.value;
    final eyeH = w * 0.11 * blinkScale + w * 0.005;
    for (final cx in [w * 0.37, w * 0.63]) {
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(cx, w * 0.42),
          width: w * 0.13,
          height: eyeH,
        ),
        math.pi,
        math.pi,
        false,
        cyan,
      );
    }

    // Blush dots, subtle.
    canvas.drawCircle(Offset(w * 0.265, w * 0.505), w * 0.02, pink);
    canvas.drawCircle(Offset(w * 0.735, w * 0.505), w * 0.02, pink);

    // Mouth: open oval while speaking, small cyan smile otherwise.
    if (mouthOpen != null) {
      final open = 0.15 + 0.85 * mouthOpen!.value;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(w / 2, w * 0.525),
          width: w * 0.11,
          height: w * 0.075 * open + w * 0.015,
        ),
        Paint()..color = const Color(0xFF7C2D12),
      );
    } else {
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(w / 2, w * 0.515),
          width: w * 0.13,
          height: w * 0.075,
        ),
        0.15 * math.pi,
        0.7 * math.pi,
        false,
        cyan,
      );
    }

    // Neck + small body with a star.
    canvas.drawRect(
      Rect.fromLTWH(w * 0.46, w * 0.64, w * 0.08, w * 0.035),
      Paint()..color = accent.withOpacity(0.7),
    );
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.30, w * 0.665, w * 0.40, w * 0.20),
      Radius.circular(w * 0.08),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(accent, Colors.white, 0.45)!,
            accent,
          ],
        ).createShader(bodyRect.outerRect),
    );
    // Four-point star emblem on the chest.
    canvas.drawPath(
      _star(Offset(w / 2, w * 0.765), w * 0.055),
      Paint()..color = Colors.white.withOpacity(0.95),
    );

    // Thinking: small orbit dot circling the head.
    if (thinking) {
      final a = orbit.value * 2 * math.pi;
      final ox = w / 2 + math.cos(a) * w * 0.48;
      final oy = w * 0.44 + math.sin(a) * w * 0.42;
      canvas.drawCircle(Offset(ox, oy), w * 0.03, Paint()..color = Colors.white);
    }
  }

  /// Old round face, kept only for the explicit Blob style.
  void _paintBlob(Canvas canvas, Size size) {
    final w = size.width;
    final dark = Paint()..color = const Color(0xFF1E293B);
    final white = Paint()..color = Colors.white;
    final pink = Paint()..color = const Color(0xFFF9A8D4).withOpacity(0.85);
    canvas.drawCircle(
      Offset(w / 2, w / 2),
      w * 0.48,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(accent, Colors.white, 0.55)!,
            accent,
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, w)),
    );
    final blinkScale = 1.0 - 0.85 * blink.value;
    for (final dx in [-w * 0.17, w * 0.17]) {
      final cx = w / 2 + dx;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, w * 0.42),
          width: w * 0.15,
          height: w * 0.15 * blinkScale,
        ),
        dark,
      );
      if (blinkScale > 0.5) {
        canvas.drawCircle(
          Offset(cx + w * 0.022, w * 0.395),
          w * 0.024,
          white,
        );
      }
    }
    canvas.drawCircle(Offset(w * 0.24, w * 0.56), w * 0.055, pink);
    canvas.drawCircle(Offset(w * 0.76, w * 0.56), w * 0.055, pink);
    final smile = Paint()
      ..color = const Color(0xFF1E293B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.025
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(center: Offset(w / 2, w * 0.62), width: w * 0.22, height: w * 0.14),
      0.15 * math.pi,
      0.7 * math.pi,
      false,
      smile,
    );
  }

  Path _triangle(Offset tip, double s) {
    return Path()
      ..moveTo(tip.dx, tip.dy - s)
      ..lineTo(tip.dx - s * 0.7, tip.dy + s * 0.5)
      ..lineTo(tip.dx + s * 0.7, tip.dy + s * 0.5)
      ..close();
  }

  /// Four-point sparkle star centred at [c] with outer radius [r].
  Path _star(Offset c, double r) {
    final inner = r * 0.32;
    final path = Path();
    for (var i = 0; i < 8; i++) {
      final a = -math.pi / 2 + i * math.pi / 4;
      final rad = i.isEven ? r : inner;
      final p = Offset(c.dx + math.cos(a) * rad, c.dy + math.sin(a) * rad);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    return path;
  }

  @override
  bool shouldRepaint(covariant _SlimRobotPainter old) =>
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
    this.style = AvatarStyle.robot,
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
