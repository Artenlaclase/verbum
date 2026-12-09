import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';

/// Composición botánica floral vectorial 100% offline (sustituye la cruz).
///
/// Dibuja flores de lirio, ramas de olivo y pétalos dorados en las esquinas
/// superior derecha e inferior izquierda con opacidad calibrada para enmarcar
/// el texto bíblico con elegancia editorial sin dificultar jamás la lectura.
class FloralBotanicalBackground extends StatelessWidget {
  final bool isDark;
  final double intensity;

  const FloralBotanicalBackground({
    super.key,
    required this.isDark,
    this.intensity = 1.0,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _FloralBotanicalPainter(
            isDark: isDark,
            intensity: intensity,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _FloralBotanicalPainter extends CustomPainter {
  final bool isDark;
  final double intensity;

  const _FloralBotanicalPainter({
    required this.isDark,
    required this.intensity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final sage = AppTheme.sageAccent;
    final petalFill = isDark ? AppTheme.ivoryText : const Color(0xFFD8B451);

    final stemPaint = Paint()
      ..color = sage.withValues(alpha: (isDark ? 0.24 : 0.28) * intensity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    final leafPaint = Paint()
      ..color = sage.withValues(alpha: (isDark ? 0.16 : 0.19) * intensity)
      ..style = PaintingStyle.fill;

    final petalFillPaint = Paint()
      ..color = petalFill.withValues(alpha: (isDark ? 0.08 : 0.14) * intensity)
      ..style = PaintingStyle.fill;

    final petalStrokePaint = Paint()
      ..color = gold.withValues(alpha: (isDark ? 0.34 : 0.42) * intensity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15;

    final stamenPaint = Paint()
      ..color = gold.withValues(alpha: (isDark ? 0.48 : 0.55) * intensity)
      ..style = PaintingStyle.fill;

    // 1. Ramo floral protagonista en esquina superior derecha
    _drawFloralBranch(
      canvas: canvas,
      anchor: Offset(size.width - 18, 22),
      scale: math.min(size.width, 460) / 380,
      angle: 0.15,
      stemPaint: stemPaint,
      leafPaint: leafPaint,
      petalFillPaint: petalFillPaint,
      petalStrokePaint: petalStrokePaint,
      stamenPaint: stamenPaint,
    );

    // 2. Composición complementaria sutil en esquina inferior izquierda
    _drawFloralBranch(
      canvas: canvas,
      anchor: Offset(24, size.height - 20),
      scale: (math.min(size.width, 460) / 460) * 0.85,
      angle: math.pi + 0.2,
      stemPaint: stemPaint,
      leafPaint: leafPaint,
      petalFillPaint: petalFillPaint,
      petalStrokePaint: petalStrokePaint,
      stamenPaint: stamenPaint,
    );
  }

  void _drawFloralBranch({
    required Canvas canvas,
    required Offset anchor,
    required double scale,
    required double angle,
    required Paint stemPaint,
    required Paint leafPaint,
    required Paint petalFillPaint,
    required Paint petalStrokePaint,
    required Paint stamenPaint,
  }) {
    canvas.save();
    canvas.translate(anchor.dx, anchor.dy);
    canvas.rotate(angle);
    canvas.scale(scale);

    // Tallo principal curvo
    final stem = Path()
      ..moveTo(14, -18)
      ..quadraticBezierTo(-24, 18, -76, 52);
    canvas.drawPath(stem, stemPaint);

    // Tallo secundario hacia brote lateral
    final sideStem = Path()
      ..moveTo(-18, 12)
      ..quadraticBezierTo(-42, 4, -64, -12);
    canvas.drawPath(sideStem, stemPaint);

    // Hojas botánicas de olivo/salvia
    _drawLeaf(canvas, const Offset(-34, 24), -0.7, 22, 8, leafPaint, stemPaint);
    _drawLeaf(canvas, const Offset(-52, 38), 0.55, 20, 7.5, leafPaint, stemPaint);
    _drawLeaf(canvas, const Offset(-14, 28), 0.9, 18, 6.5, leafPaint, stemPaint);
    _drawLeaf(canvas, const Offset(-46, 2), -1.1, 16, 6, leafPaint, stemPaint);

    // Flor principal abierta (6 pétalos de lirio/flor silvestre)
    _drawBlossom(
      canvas: canvas,
      center: const Offset(-18, 14),
      radius: 26,
      petals: 6,
      fillPaint: petalFillPaint,
      strokePaint: petalStrokePaint,
      centerPaint: stamenPaint,
    );

    // Flor secundaria más pequeña
    _drawBlossom(
      canvas: canvas,
      center: const Offset(-66, -12),
      radius: 16,
      petals: 5,
      fillPaint: petalFillPaint,
      strokePaint: petalStrokePaint,
      centerPaint: stamenPaint,
    );

    // Capullo terminal
    _drawBlossom(
      canvas: canvas,
      center: const Offset(-78, 52),
      radius: 11,
      petals: 5,
      fillPaint: petalFillPaint,
      strokePaint: petalStrokePaint,
      centerPaint: stamenPaint,
    );

    canvas.restore();
  }

  void _drawLeaf(
    Canvas canvas,
    Offset origin,
    double angle,
    double length,
    double width,
    Paint fill,
    Paint stroke,
  ) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.rotate(angle);
    final path = Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(length * 0.5, -width, length, 0)
      ..quadraticBezierTo(length * 0.5, width, 0, 0)
      ..close();
    canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);
    canvas.restore();
  }

  void _drawBlossom({
    required Canvas canvas,
    required Offset center,
    required double radius,
    required int petals,
    required Paint fillPaint,
    required Paint strokePaint,
    required Paint centerPaint,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    final step = (2 * math.pi) / petals;
    for (int i = 0; i < petals; i++) {
      canvas.save();
      canvas.rotate(i * step);
      final petal = Path()
        ..moveTo(0, 0)
        ..cubicTo(
          radius * 0.35,
          -radius * 0.42,
          radius * 0.88,
          -radius * 0.34,
          radius,
          0,
        )
        ..cubicTo(
          radius * 0.88,
          radius * 0.34,
          radius * 0.35,
          radius * 0.42,
          0,
          0,
        )
        ..close();
      canvas.drawPath(petal, fillPaint);
      canvas.drawPath(petal, strokePaint);
      canvas.restore();
    }
    canvas.drawCircle(Offset.zero, radius * 0.14, centerPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FloralBotanicalPainter oldDelegate) {
    return oldDelegate.isDark != isDark || oldDelegate.intensity != intensity;
  }
}
