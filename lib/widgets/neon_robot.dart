import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/avatar_state_service.dart';

/// Phase 4 (home redesign) — the cute neon robot from Rakibul's reference
/// picture, drawn with [CustomPainter] so the APK stays small (no image
/// assets).
///
/// The picture robot (Phase 5: Dynamic Lucid pink restyle): white/pink
/// rounded head with a dark face-screen, HOT-PINK happy closed eyes +
/// smile, BIG HEADPHONES, a GOLD CROWN, glowing pink ear cups, white/pink
/// body with a glowing pink "R" on the chest, one arm raised waving and
/// the other holding a glowing pink holographic card, standing on a
/// glowing pink platform with pink orbit rings.
///
/// [NeonRobot] is the full body (home centre stage). [NeonRobotFace] is
/// the head only (profile card avatar + floating bubble). Both animate:
/// gentle bob + blink; while speaking the smile becomes an opening mouth.
class NeonRobot extends StatefulWidget {
  final double size;
  final AvatarState state;
  final VoidCallback? onTap;

  const NeonRobot({
    super.key,
    this.size = 190,
    this.state = AvatarState.idle,
    this.onTap,
  });

  @override
  State<NeonRobot> createState() => _NeonRobotState();
}

class _NeonRobotState extends State<NeonRobot> with TickerProviderStateMixin {
  late final AnimationController _bob;
  late final AnimationController _blinkCycle;
  late final AnimationController _mouth;

  @override
  void initState() {
    super.initState();
    _bob = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat(reverse: true);
    // Blink without timers: a 4.2 s repeating cycle; the painter
    // blinks briefly near the end of each cycle. (A Future.delayed
    // blink leaves a pending fake timer that fails widget tests.)
    _blinkCycle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    )..repeat();
    _mouth = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _bob.dispose();
    _blinkCycle.dispose();
    _mouth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.size;
    final h = widget.size * 1.2;
    Widget core = AnimatedBuilder(
      animation: _bob,
      builder: (_, child) => Transform.translate(
        offset: Offset(0, math.sin(_bob.value * math.pi) * 2.5),
        child: child,
      ),
      child: SizedBox(
        width: w,
        height: h,
        child: CustomPaint(
          painter: NeonRobotPainter(
            blinkCycle: _blinkCycle,
            mouthOpen: widget.state == AvatarState.speaking ? _mouth : null,
          ),
        ),
      ),
    );
    if (widget.onTap != null) {
      core = GestureDetector(onTap: widget.onTap, child: core);
    }
    return core;
  }
}

/// Head-only neon robot (profile card + floating bubble). Same face as
/// [NeonRobot], drawn in a 100x100 box.
class NeonRobotFace extends StatefulWidget {
  final double size;
  final AvatarState state;

  const NeonRobotFace({
    super.key,
    this.size = 48,
    this.state = AvatarState.idle,
  });

  @override
  State<NeonRobotFace> createState() => _NeonRobotFaceState();
}

class _NeonRobotFaceState extends State<NeonRobotFace>
    with SingleTickerProviderStateMixin {
  late final AnimationController _blinkCycle;

  @override
  void initState() {
    super.initState();
    // Timer-free blink (see _NeonRobotState).
    _blinkCycle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    )..repeat();
  }

  @override
  void dispose() {
    _blinkCycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: CustomPaint(
        painter: _NeonRobotFacePainter(blinkCycle: _blinkCycle),
      ),
    );
  }
}

/// Blink amount (0 = eyes open, 1 = fully shut) for a point in the
/// 4.2 s blink cycle: eyes stay open for the first 94% of the cycle,
/// then shut and reopen over the last 6%. Pure function, unit-tested.
double blinkAmountFor(double cycleValue) {
  if (cycleValue < 0.94) return 0;
  final p = (cycleValue - 0.94) / 0.06;
  return p < 0.5 ? p * 2 : (1 - p) * 2;
}

/// Full-body robot painter. Draws in a 200x240 box, scaled to the widget
/// size by [paint].
class NeonRobotPainter extends CustomPainter {
  final Animation<double> blinkCycle;
  final Animation<double>? mouthOpen;

  NeonRobotPainter({required this.blinkCycle, this.mouthOpen})
    : super(
        repaint: Listenable.merge([
          blinkCycle,
          if (mouthOpen != null) mouthOpen,
        ]),
      );

  @override
  void paint(Canvas canvas, Size size) {
    // Scale the 200x240 drawing box to the widget size.
    final s = size.width / 200;
    canvas.scale(s, s);
    _drawFullRobot(canvas);
  }

  void _drawFullRobot(Canvas canvas) {
    // --- Glowing platform under the feet ---
    final platformGlow = Paint()
      ..color = const Color(0xFFFF2E93).withOpacity(0.55)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(100, 222), width: 132, height: 22),
      platformGlow,
    );
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(100, 221), width: 104, height: 15),
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFF9A8D4), Color(0xFFDB2777)],
        ).createShader(const Rect.fromLTWH(48, 213, 104, 15)),
    );

    // --- Orbit rings (tilted ellipses around the robot) ---
    _orbitRing(
      canvas,
      const Offset(100, 148),
      196,
      46,
      -0.26,
      const Color(0xFFFF2E93),
    );
    _orbitRing(
      canvas,
      const Offset(100, 168),
      168,
      38,
      0.2,
      const Color(0xFFF472B6),
    );

    // --- Waving arm (viewer right): raised, open palm ---
    final armPaint = Paint()
      ..color = const Color(0xFFDCE8FF)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 16;
    canvas.drawLine(const Offset(140, 136), const Offset(166, 102), armPaint);
    // Open waving hand: palm + three fingers + thumb (held high and
    // clear of the head so the wave reads at small sizes).
    final handPaint = Paint()..color = const Color(0xFFEAF2FF);
    canvas.drawCircle(const Offset(174, 92), 11.5, handPaint);
    canvas.drawCircle(const Offset(164, 77), 5.5, handPaint);
    canvas.drawCircle(const Offset(174, 74), 5.5, handPaint);
    canvas.drawCircle(const Offset(184, 77), 5.5, handPaint);
    canvas.drawCircle(const Offset(161, 93), 4.5, handPaint);

    // --- Resting arm (viewer left): hangs down ---
    canvas.drawLine(
      const Offset(60, 136),
      const Offset(50, 172),
      Paint()
        ..color = const Color(0xFFDCE8FF)
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 15,
    );
    canvas.drawCircle(const Offset(49, 175), 8.5, handPaint);

    // --- Neck + body ---
    canvas.drawRect(
      const Rect.fromLTWH(92, 116, 16, 12),
      Paint()..color = const Color(0xFF7FB0FF),
    );
    final bodyRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(60, 124, 80, 74),
      const Radius.circular(24),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFFFFF), Color(0xFF7FB0FF)],
        ).createShader(bodyRect.outerRect),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..color = const Color(0xFF60A5FA).withOpacity(0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // --- Chest screen with glowing "R" ---
    final chestRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(76, 136, 48, 38),
      const Radius.circular(12),
    );
    canvas.drawRRect(chestRect, Paint()..color = const Color(0xFF0A0F24));
    final rPainter = TextPainter(
      text: const TextSpan(
        text: 'R',
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w900,
          color: Color(0xFFFF2E93),
          shadows: [
            Shadow(color: Color(0xFFFF2E93), blurRadius: 10),
            Shadow(color: Color(0xFFFF2E93), blurRadius: 22),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    rPainter.paint(
      canvas,
      Offset(100 - rPainter.width / 2, 155 - rPainter.height / 2),
    );

    _drawHead(canvas);
  }

  void _drawHead(Canvas canvas) {
    // Gold crown (Phase 5 picture: the robot wears a crown).
    _drawCrown(canvas, const Offset(100, 24), 1.0);

    // Head glow halo.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(26, 32, 148, 88),
        const Radius.circular(38),
      ),
      Paint()
        ..color = const Color(0xFFEC4899).withOpacity(0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );

    // Head: white-to-light-blue rounded rect.
    final headRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(28, 34, 144, 84),
      const Radius.circular(36),
    );
    canvas.drawRRect(
      headRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFC7D6FF), Color(0xFF8FB4FF)],
        ).createShader(headRect.outerRect),
    );
    canvas.drawRRect(
      headRect,
      Paint()
        ..color = const Color(0xFFEC4899).withOpacity(0.8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Big headphones (Phase 5 picture): headband arc over the head +
    // glowing pink ear cups on both sides.
    final band = Paint()
      ..color = const Color(0xFF1F2937)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      const Rect.fromLTWH(22, 6, 156, 92),
      math.pi * 1.05,
      math.pi * 0.9,
      false,
      band,
    );
    for (final cx in [24.0, 176.0]) {
      canvas.drawCircle(
        Offset(cx, 76),
        14,
        Paint()..color = const Color(0xFFFF2E93).withOpacity(0.35),
      );
      canvas.drawCircle(
        Offset(cx, 76),
        11,
        Paint()..color = const Color(0xFF1F2937),
      );
      canvas.drawCircle(
        Offset(cx, 76),
        11,
        Paint()
          ..color = const Color(0xFFFF2E93)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
      canvas.drawCircle(
        Offset(cx, 76),
        5,
        Paint()..color = const Color(0xFFF9A8D4).withOpacity(0.8),
      );
    }

    _drawFace(canvas, const Offset(100, 76), 1.0);
  }

  /// Gold crown, centred at [c], scaled by [k] (Phase 5 picture).
  void _drawCrown(Canvas canvas, Offset c, double k) {
    final gold = Paint()..color = const Color(0xFFFBBF24);
    final goldDark = Paint()..color = const Color(0xFFD97706);
    final path = Path()
      ..moveTo(c.dx - 26 * k, c.dy + 8 * k)
      ..lineTo(c.dx - 26 * k, c.dy - 6 * k)
      ..lineTo(c.dx - 13 * k, c.dy + 1 * k)
      ..lineTo(c.dx, c.dy - 12 * k)
      ..lineTo(c.dx + 13 * k, c.dy + 1 * k)
      ..lineTo(c.dx + 26 * k, c.dy - 6 * k)
      ..lineTo(c.dx + 26 * k, c.dy + 8 * k)
      ..close();
    canvas.drawPath(path, gold);
    canvas.drawPath(path, goldDark..style = PaintingStyle.stroke..strokeWidth = 1.5 * k);
    for (final dx in [-26.0, 0.0, 26.0]) {
      canvas.drawCircle(
        Offset(c.dx + dx * k, c.dy - (dx == 0 ? 12 : 6) * k),
        3 * k,
        Paint()..color = const Color(0xFFFDE68A),
      );
    }
    canvas.drawCircle(
      Offset(c.dx, c.dy + 1 * k),
      2.5 * k,
      Paint()..color = const Color(0xFFFF2E93),
    );
  }

  /// Face screen + happy eyes + smile, centred at [c], scaled by [k].
  /// Shared shape with the face-only painter; the full robot also gets
  /// a speaking mouth when [mouthOpen] is set.
  void _drawFace(Canvas canvas, Offset c, double k) {
    // Dark face screen.
    final screenRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: c, width: 120 * k, height: 62 * k),
      Radius.circular(26 * k),
    );
    canvas.drawRRect(
      screenRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Color(0xFF131A3A), Color(0xFF05070F)],
        ).createShader(screenRect.outerRect),
    );

    // Happy eyes: two hot-pink upward arcs (blink squashes them).
    final blinkScale = 1.0 - 0.8 * blinkAmountFor(blinkCycle.value);
    final cyan = Paint()
      ..color = const Color(0xFFFF2E93)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5 * k
      ..strokeCap = StrokeCap.round;
    for (final dx in [-24.0, 24.0]) {
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(c.dx + dx * k, c.dy - 4 * k),
          width: 24 * k,
          height: (14 * blinkScale + 1) * k,
        ),
        math.pi,
        math.pi,
        false,
        cyan,
      );
    }

    // Blush dots.
    final pink = Paint()..color = const Color(0xFFF9A8D4).withOpacity(0.7);
    canvas.drawCircle(Offset(c.dx - 42 * k, c.dy + 14 * k), 3.5 * k, pink);
    canvas.drawCircle(Offset(c.dx + 42 * k, c.dy + 14 * k), 3.5 * k, pink);

    // Mouth: open oval while speaking, small cyan smile otherwise.
    if (mouthOpen != null) {
      final open = 0.15 + 0.85 * mouthOpen!.value;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(c.dx, c.dy + 16 * k),
          width: 20 * k,
          height: (13 * open + 3) * k,
        ),
        Paint()..color = const Color(0xFF7C2D12),
      );
    } else {
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(c.dx, c.dy + 14 * k),
          width: 20 * k,
          height: 10 * k,
        ),
        0.15 * math.pi,
        0.7 * math.pi,
        false,
        cyan,
      );
    }
  }

  void _orbitRing(
    Canvas canvas,
    Offset center,
    double w,
    double h,
    double tilt,
    Color color,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(tilt);
    final rect = Rect.fromCenter(center: Offset.zero, width: w, height: h);
    canvas.drawOval(
      rect,
      Paint()
        ..color = color.withOpacity(0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawOval(
      rect,
      Paint()
        ..color = color.withOpacity(0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant NeonRobotPainter old) => true;
}

/// Face-only painter (100x100 box): antenna, head, ear rings, screen,
/// happy eyes, smile. Used by [NeonRobotFace].
class _NeonRobotFacePainter extends CustomPainter {
  final Animation<double> blinkCycle;

  _NeonRobotFacePainter({required this.blinkCycle})
    : super(repaint: blinkCycle);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    canvas.scale(s, s);
    // Gold crown (Phase 5 picture) + headphone band.
    final gold = Paint()..color = const Color(0xFFFBBF24);
    final crown = Path()
      ..moveTo(37, 18)
      ..lineTo(37, 11)
      ..lineTo(43.5, 14.5)
      ..lineTo(50, 7)
      ..lineTo(56.5, 14.5)
      ..lineTo(63, 11)
      ..lineTo(63, 18)
      ..close();
    canvas.drawPath(crown, gold);
    canvas.drawArc(
      const Rect.fromLTWH(11, 3, 78, 46),
      math.pi * 1.05,
      math.pi * 0.9,
      false,
      Paint()
        ..color = const Color(0xFF1F2937)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round,
    );

    // Head glow + head.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(13, 16, 74, 44),
        const Radius.circular(19),
      ),
      Paint()
        ..color = const Color(0xFFEC4899).withOpacity(0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    final headRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(14, 17, 72, 42),
      const Radius.circular(18),
    );
    canvas.drawRRect(
      headRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFC7D6FF), Color(0xFF8FB4FF)],
        ).createShader(headRect.outerRect),
    );
    canvas.drawRRect(
      headRect,
      Paint()
        ..color = const Color(0xFFEC4899).withOpacity(0.8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Headphone ear cups (Phase 5 picture): dark cups, pink ring.
    for (final cx in [12.0, 88.0]) {
      canvas.drawCircle(
        Offset(cx, 38),
        7,
        Paint()..color = const Color(0xFFFF2E93).withOpacity(0.35),
      );
      canvas.drawCircle(
        Offset(cx, 38),
        5.5,
        Paint()..color = const Color(0xFF1F2937),
      );
      canvas.drawCircle(
        Offset(cx, 38),
        5.5,
        Paint()
          ..color = const Color(0xFFFF2E93)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }

    // Face screen.
    final screenRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(20, 22, 60, 31),
      const Radius.circular(13),
    );
    canvas.drawRRect(
      screenRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF131A3A), Color(0xFF05070F)],
        ).createShader(screenRect.outerRect),
    );

    // Happy eyes (blink squashes them) + smile + blush.
    final blinkScale = 1.0 - 0.8 * blinkAmountFor(blinkCycle.value);
    final cyan = Paint()
      ..color = const Color(0xFFFF2E93)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (final cx in [38.0, 62.0]) {
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(cx, 36),
          width: 12,
          height: 7 * blinkScale + 0.5,
        ),
        math.pi,
        math.pi,
        false,
        cyan,
      );
    }
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(50, 46), width: 10, height: 5),
      0.15 * math.pi,
      0.7 * math.pi,
      false,
      cyan,
    );
    final pink = Paint()..color = const Color(0xFFF9A8D4).withOpacity(0.7);
    canvas.drawCircle(const Offset(28, 45), 2, pink);
    canvas.drawCircle(const Offset(72, 45), 2, pink);
  }

  @override
  bool shouldRepaint(covariant _NeonRobotFacePainter old) => false;
}

/// Purple swash underline, like the one under "I love developing apps ♡"
/// and "How can I help you?" in the reference picture.
class SwashUnderline extends StatelessWidget {
  final double width;
  final Color color;

  const SwashUnderline({
    super.key,
    this.width = 90,
    this.color = const Color(0xFFEC4899),
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(width, 7),
      painter: _SwashPainter(color: color),
    );
  }
}

class _SwashPainter extends CustomPainter {
  final Color color;
  const _SwashPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..moveTo(2, size.height * 0.6)
      ..quadraticBezierTo(
        size.width * 0.5,
        size.height * 1.4,
        size.width - 2,
        size.height * 0.2,
      );
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SwashPainter old) => old.color != color;
}

/// A tilted glowing ellipse border — the orbital rings around the Agent
/// pill and the robot in the reference picture.
class OrbitRing extends StatelessWidget {
  final double width;
  final double height;
  final double tilt;
  final Color color;

  const OrbitRing({
    super.key,
    required this.width,
    required this.height,
    this.tilt = -0.25,
    this.color = const Color(0xFFEC4899),
  });

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: tilt,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.all(
            Radius.elliptical(width / 2, height / 2),
          ),
          border: Border.all(color: color.withOpacity(0.55), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: color.withOpacity(0.35),
              blurRadius: 10,
              spreadRadius: 1,
            ),
          ],
        ),
      ),
    );
  }
}

/// Seeded starfield for the dark neon home background.
class NeonStarfield extends StatelessWidget {
  final int count;

  const NeonStarfield({super.key, this.count = 90});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _StarPainter(count: count));
  }
}

class _StarPainter extends CustomPainter {
  final int count;
  const _StarPainter({required this.count});

  @override
  void paint(Canvas canvas, Size size) {
    final rand = math.Random(42); // fixed seed: stable sky, no flicker
    for (var i = 0; i < count; i++) {
      final x = rand.nextDouble() * size.width;
      final y = rand.nextDouble() * size.height;
      final r = 0.7 + rand.nextDouble() * 1.5;
      final a = 0.35 + rand.nextDouble() * 0.65;
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()..color = Colors.white.withOpacity(a),
      );
      // A few stars get a sparkle cross.
      if (rand.nextDouble() < 0.08) {
        final cross = Paint()
          ..color = Colors.white.withOpacity(a)
          ..strokeWidth = 1
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(x - 4, y), Offset(x + 4, y), cross);
        canvas.drawLine(Offset(x, y - 4), Offset(x, y + 4), cross);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StarPainter old) => old.count != count;
}

/// Time-of-day word for the home greeting ("good morning/afternoon/
/// evening"), from the actual clock — the picture shows "afternoon" in
/// purple. Night (22:00–04:59) returns '' so the greeting is just
/// "Hello." Pure function, unit-tested.
String neonTimeOfDayWord(DateTime now) {
  final h = now.hour;
  if (h >= 5 && h < 12) return 'morning';
  if (h >= 12 && h < 17) return 'afternoon';
  if (h >= 17 && h < 22) return 'evening';
  return '';
}
