import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Phase 4 — gentle zero-gravity drift: a slow, continuous sine bob
/// so the home avatar and floating icons feel alive. Soft and slow
/// on purpose (a few dp, several seconds per cycle); [phase] staggers
/// siblings so they do not all move in lock-step.
///
/// Pure presentation — no state, no platform calls — so it is safe to
/// wrap anything (avatar, icon, card) in it.
class ZeroGravityFloat extends StatefulWidget {
  final Widget child;

  /// Peak vertical drift in logical pixels (default 4).
  final double amplitude;

  /// One full up-down cycle (default 3.6 s — slow).
  final Duration duration;

  /// Phase offset in radians, for staggering siblings.
  final double phase;

  const ZeroGravityFloat({
    super.key,
    required this.child,
    this.amplitude = 4,
    this.duration = const Duration(milliseconds: 3600),
    this.phase = 0,
  });

  @override
  State<ZeroGravityFloat> createState() => _ZeroGravityFloatState();
}

class _ZeroGravityFloatState extends State<ZeroGravityFloat>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final angle = _controller.value * 2 * math.pi + widget.phase;
        return Transform.translate(
          offset: Offset(0, math.sin(angle) * widget.amplitude),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
