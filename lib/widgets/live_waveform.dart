import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Phase 3 — small animated waveform for live sessions (Home live card
/// + overlay compact live screen). Pure Flutter, no assets: 5 bars that
/// dance on a sine wave while [active] and sit flat when idle.
class LiveWaveform extends StatefulWidget {
  final bool active;
  final double height;
  final Color color;

  const LiveWaveform({
    super.key,
    required this.active,
    this.height = 28,
    this.color = const Color(0xFF22D3EE),
  });

  @override
  State<LiveWaveform> createState() => _LiveWaveformState();
}

class _LiveWaveformState extends State<LiveWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        return SizedBox(
          height: widget.height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(5, (i) {
              final phase = _ctrl.value * 2 * math.pi + i * 0.9;
              final frac = widget.active
                  ? 0.3 + 0.7 * (0.5 + 0.5 * math.sin(phase))
                  : 0.18;
              return Container(
                width: 3.5,
                height: widget.height * frac,
                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}
