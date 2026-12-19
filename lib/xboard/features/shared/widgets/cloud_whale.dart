import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A single entrance animation. The native splash is dismissed as soon as
/// Flutter can draw; no timer gates navigation or intercepts user input.
class CloudWhale extends StatelessWidget {
  const CloudWhale({super.key, this.compact = false});

  final bool compact;
  static const art = 'assets/images/cloud_whale.png';

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final still = MediaQuery.disableAnimationsOf(context);
    final size = compact ? 104.0 : 164.0;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(compact ? 22 : 26),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomLeft,
                end: Alignment.topRight,
                colors: dark
                    ? const [
                        Color(0xff071b55),
                        Color(0xff0646a0),
                        Color(0xff008ec4),
                      ]
                    : const [
                        Color(0xff0038d8),
                        Color(0xff037bfa),
                        Color(0xff26d7fa),
                      ],
              ),
            ),
            child: SizedBox(
              height: size,
              width: double.infinity,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: still ? 1.0 : 0.0, end: 1.0),
                duration: still
                    ? Duration.zero
                    : const Duration(milliseconds: 1300),
                builder: (_, t, child) => CustomPaint(
                  painter: _Wake(t),
                  child: Center(child: child),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: size * .09),
                  child: Image.asset(
                    art,
                    fit: BoxFit.contain,
                    cacheWidth: compact ? 480 : 720,
                    errorBuilder: (_, __, ___) =>
                        Image.asset('assets/images/icon.png'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Wake extends CustomPainter {
  final double t;
  const _Wake(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final phase = Curves.easeOutCubic.transform(t);
    for (var j = 0; j < 3; j++) {
      final y = h * (.60 + .09 * j);
      final path = Path()..moveTo(0, y);
      for (var i = 0; i <= 60; i++) {
        final x = i / 60;
        final angle = math.pi * (2.1 * x - .66 * phase + .19 * j);
        path.lineTo(
          w * x,
          y + h * (.13 * math.sin(angle) + .04 * math.cos(2 * angle)),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.white.withValues(alpha: .28 - .05 * j)
          ..strokeWidth = 1,
      );
      path
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = Colors.white.withValues(alpha: .085),
      );
    }
    for (final (x, y, r) in const [
      (.12, .38, .041),
      (.17, .24, .015),
      (.24, .66, .022),
      (.79, .31, .026),
      (.84, .47, .050),
      (.88, .22, .014),
    ]) {
      final drift = (1 - phase) * h;
      final center = Offset(w * x + drift * .04, h * y + drift * (.18 + r * 3));
      final radius = r * h;
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = const Color(0x24ffffff),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0x85ffffff)
          ..strokeWidth = .8,
      );
      canvas.drawCircle(
        center.translate(-radius * .26, -radius * .46),
        radius * .19,
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(_Wake oldDelegate) => oldDelegate.t != t;
}
