import 'package:flutter/material.dart';

/// Minimal geometric Warframe Lotus silhouette rendered cleanly at any DPI.
class LotusMark extends StatelessWidget {
  const LotusMark({
    super.key,
    this.size = 36,
    this.color = const Color(0xFFF4F4F5),
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size * 0.68),
      painter: _LotusPainter(color),
    );
  }
}

class _LotusPainter extends CustomPainter {
  const _LotusPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Center tall diamond spear petal with subtle inner slit.
    final center = Path()
      ..moveTo(cx, h * 0.02)
      ..cubicTo(cx + w * 0.07, h * 0.24, cx + w * 0.085, h * 0.48, cx + w * 0.028, h * 0.72)
      ..lineTo(cx, h * 0.64)
      ..lineTo(cx - w * 0.028, h * 0.72)
      ..cubicTo(cx - w * 0.085, h * 0.48, cx - w * 0.07, h * 0.24, cx, h * 0.02)
      ..close();
    canvas.drawPath(center, fill);

    // Draw mirrored left/right petals.
    for (final dir in const [-1.0, 1.0]) {
      // Inner rising curved blade petal.
      final inner = Path()
        ..moveTo(cx + dir * w * 0.085, h * 0.76)
        ..cubicTo(
          cx + dir * w * 0.14,
          h * 0.56,
          cx + dir * w * 0.20,
          h * 0.34,
          cx + dir * w * 0.29,
          h * 0.22,
        )
        ..cubicTo(
          cx + dir * w * 0.29,
          h * 0.42,
          cx + dir * w * 0.24,
          h * 0.62,
          cx + dir * w * 0.15,
          h * 0.80,
        )
        ..close();
      canvas.drawPath(inner, fill);

      // Outer sweeping wing blade.
      final outer = Path()
        ..moveTo(cx + dir * w * 0.18, h * 0.83)
        ..cubicTo(
          cx + dir * w * 0.30,
          h * 0.64,
          cx + dir * w * 0.41,
          h * 0.53,
          cx + dir * w * 0.49,
          h * 0.48,
        )
        ..cubicTo(
          cx + dir * w * 0.44,
          h * 0.69,
          cx + dir * w * 0.33,
          h * 0.84,
          cx + dir * w * 0.19,
          h * 0.90,
        )
        ..close();
      canvas.drawPath(outer, fill);
    }

    // Small base point completing the Lotus symmetry.
    final base = Path()
      ..moveTo(cx, h * 0.78)
      ..lineTo(cx + w * 0.048, h * 0.88)
      ..lineTo(cx, h * 0.98)
      ..lineTo(cx - w * 0.048, h * 0.88)
      ..close();
    canvas.drawPath(base, fill);
  }

  @override
  bool shouldRepaint(covariant _LotusPainter oldDelegate) =>
      oldDelegate.color != color;
}
