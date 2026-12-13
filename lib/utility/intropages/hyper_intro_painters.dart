import 'dart:math' as math;

import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:flutter/material.dart';

/// Shared geometry and easing helpers for the hyper-frame onboarding and
/// Atomic Energy tour vector painters.
abstract final class HyperIntroCanvas {
  static double easeOutCubic(double x) {
    final t = x.clamp(0.0, 1.0);
    final inv = 1.0 - t;
    return 1.0 - inv * inv * inv;
  }

  static double easeInOutCubic(double x) {
    final t = x.clamp(0.0, 1.0);
    return t < 0.5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3) / 2;
  }

  /// Faint technical grid behind every tour illustration.
  static void paintBackgroundGrid(Canvas canvas, Size size, AtomicColors c) {
    final paint = Paint()
      ..color = c.outline.withValues(alpha: 0.45)
      ..strokeWidth = 0.7;
    const step = 22.0;
    for (double x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  static void paintSurfaceCard(
    Canvas canvas,
    Rect rect,
    AtomicColors c, {
    bool accent = false,
    double radius = 10,
    double borderWidth = 1.6,
  }) {
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    canvas.drawRRect(
      rr,
      Paint()
        ..color = c.surface
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..color = accent ? c.accentText : c.outlineStrong
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth,
    );
  }

  static void paintBar(
    Canvas canvas,
    double x,
    double y,
    double w, {
    double h = 5,
    required Color color,
  }) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, w, h), Radius.circular(h / 2)),
      Paint()..color = color,
    );
  }

  /// Draws the 3-orbit Atomic emblem aligned to the app icon & SVG palette.
  static void paintOrbitalAtom(
    Canvas canvas,
    Offset center,
    double radius,
    double phaseRad,
    AtomicColors c,
  ) {
    final strokeW = math.max(1.8, radius * 0.085);
    final angles = [-math.pi / 6, math.pi / 6, math.pi / 2];
    final trackColors = [
      c.outlineStrong,
      c.textPrimary,
      c.accent,
    ];
    final nodeColors = [
      c.danger,
      c.info,
      c.accent,
    ];

    for (var i = 0; i < 3; i++) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angles[i]);
      final rect = Rect.fromCenter(
          center: Offset.zero, width: radius * 2, height: radius * 0.78);
      canvas.drawOval(
        rect,
        Paint()
          ..color = trackColors[i]
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW,
      );
      final theta = phaseRad + i * 2.1;
      final px = math.cos(theta) * radius;
      final py = math.sin(theta) * radius * 0.39;
      canvas.drawCircle(
        Offset(px, py),
        radius * 0.145,
        Paint()..color = nodeColors[i],
      );
      canvas.restore();
    }

    canvas.drawCircle(center, radius * 0.25, Paint()..color = c.accent);
    canvas.drawCircle(
      center,
      radius * 0.105,
      Paint()
        ..color = c.onInverse == AtomicPalette.black
            ? AtomicPalette.gray50
            : c.surface,
    );
  }
}

/// Painter for the 4 App Onboarding slides (`grid`, `editor`, `sync`, `lock`).
class AppIntroHyperPainter extends CustomPainter {
  const AppIntroHyperPainter({
    required this.sceneIndex,
    required this.t,
    required this.reduced,
    required this.colors,
  });

  final int sceneIndex;
  final double t;
  final bool reduced;
  final AtomicColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    HyperIntroCanvas.paintBackgroundGrid(canvas, size, colors);
    final phase = reduced ? 0.5 : (t * 2.0) % 1.0;
    final spin = reduced ? 0.45 : t * math.pi * 4.0;
    switch (sceneIndex) {
      case 0:
        _paintGrid(canvas, size, phase, spin);
      case 1:
        _paintEditor(canvas, size, phase, spin);
      case 2:
        _paintSync(canvas, size, phase, spin);
      case 3:
      default:
        _paintLock(canvas, size, phase, spin);
    }
  }

  void _paintGrid(Canvas canvas, Size size, double phase, double spin) {
    final w = size.width;
    final h = size.height;
    final colW = w * 0.35;
    final specs = [
      (col: 0, y: 0.10, ch: 0.36, delay: 0.00, accent: false),
      (col: 0, y: 0.51, ch: 0.36, delay: 0.08, accent: false),
      (col: 1, y: 0.10, ch: 0.27, delay: 0.04, accent: false),
      (col: 1, y: 0.42, ch: 0.45, delay: 0.12, accent: true),
    ];
    final pulse = 0.5 + 0.5 * math.sin(spin);

    for (final s in specs) {
      final raw =
          phase < 0.85 ? (phase - s.delay) * 2.2 : 1.0 - (phase - 0.85) / 0.15;
      final enter = reduced ? 1.0 : HyperIntroCanvas.easeOutCubic(raw);
      final x = w * (s.col == 0 ? 0.13 : 0.52);
      final y = h * s.y + (1.0 - enter) * 14.0;
      final ch = h * s.ch;

      canvas.save();
      final rect = Rect.fromLTWH(x, y, colW, ch);
      HyperIntroCanvas.paintSurfaceCard(
        canvas,
        rect,
        colors,
        accent: s.accent,
        borderWidth: s.accent ? 2.2 : 1.4,
      );
      HyperIntroCanvas.paintBar(canvas, x + 10, y + 10, colW * 0.42,
          h: 3.5, color: colors.textSecondary);
      HyperIntroCanvas.paintBar(canvas, x + 10, y + 20, colW * 0.72,
          h: 6, color: colors.textPrimary);
      HyperIntroCanvas.paintBar(canvas, x + 10, y + 32, colW * 0.54,
          h: 4, color: colors.outlineStrong);
      if (s.accent) {
        canvas.drawCircle(
          Offset(x + colW - 12, y + 12),
          3.8 + (reduced ? 0 : pulse * 1.4),
          Paint()..color = colors.accent,
        );
      }
      canvas.restore();
    }
  }

  void _paintEditor(Canvas canvas, Size size, double phase, double spin) {
    final w = size.width;
    final h = size.height;
    final rect = Rect.fromLTWH(w * 0.14, h * 0.10, w * 0.72, h * 0.80);
    HyperIntroCanvas.paintSurfaceCard(canvas, rect, colors, radius: 12);

    final x = rect.left + 16;
    HyperIntroCanvas.paintBar(canvas, x, rect.top + 14, rect.width * 0.34,
        h: 4, color: colors.textSecondary);
    canvas.drawLine(
      Offset(x, rect.top + 28),
      Offset(rect.right - 16, rect.top + 28),
      Paint()
        ..color = colors.outline
        ..strokeWidth = 1.2,
    );
    HyperIntroCanvas.paintBar(canvas, x, rect.top + 38, rect.width * 0.62,
        h: 8, color: colors.textPrimary);

    var y = rect.top + 62;
    for (var i = 0; i < 3; i++) {
      final threshold = 0.15 + i * 0.25;
      final checked = reduced ? i < 2 : (phase > threshold && phase < 0.92);
      final box = Rect.fromLTWH(x, y, 13, 13);
      final rBox = RRect.fromRectAndRadius(box, const Radius.circular(3.5));
      if (checked) {
        canvas.drawRRect(rBox, Paint()..color = colors.accent);
        final tick = Path()
          ..moveTo(box.left + 3.0, box.top + 6.5)
          ..lineTo(box.left + 5.6, box.top + 9.2)
          ..lineTo(box.left + 10.0, box.top + 4.0);
        canvas.drawPath(
          tick,
          Paint()
            ..color = colors.onAccent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      } else {
        canvas.drawRRect(
          rBox,
          Paint()
            ..color = colors.textPrimary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
      final lineW = rect.width * (i == 2 ? 0.38 : 0.56);
      HyperIntroCanvas.paintBar(
        canvas,
        x + 22,
        y + 3.5,
        lineW,
        h: 5.5,
        color: checked ? colors.outlineStrong : colors.textPrimary,
      );
      if (i == 2) {
        final blink =
            reduced ? 1.0 : (0.35 + 0.65 * (0.5 + 0.5 * math.sin(spin * 2)));
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x + 22 + lineW + 6, y, 2.5, 13),
              const Radius.circular(1.2)),
          Paint()..color = colors.accent.withValues(alpha: blink),
        );
      }
      y += 26;
    }
  }

  void _paintSync(Canvas canvas, Size size, double phase, double spin) {
    final w = size.width;
    final h = size.height;
    final left = Rect.fromLTWH(w * 0.08, h * 0.25, w * 0.25, h * 0.50);
    final right = Rect.fromLTWH(w * 0.67, h * 0.25, w * 0.25, h * 0.50);

    final glow = !reduced && phase > 0.45 && phase < 0.70
        ? (1.0 - (phase - 0.57).abs() / 0.13).clamp(0.0, 1.0)
        : 0.0;

    HyperIntroCanvas.paintSurfaceCard(canvas, left, colors,
        accent: true, radius: 12);
    HyperIntroCanvas.paintSurfaceCard(
      canvas,
      right,
      colors,
      accent: glow > 0.2 || reduced,
      borderWidth: glow > 0.2 ? 2.4 : 1.6,
      radius: 12,
    );

    for (final r in [left, right]) {
      HyperIntroCanvas.paintBar(canvas, r.left + 8, r.top + 12, r.width * 0.52,
          h: 3.5, color: colors.textSecondary);
      HyperIntroCanvas.paintBar(canvas, r.left + 8, r.top + 22, r.width * 0.72,
          h: 5.5, color: colors.textPrimary);
      HyperIntroCanvas.paintBar(canvas, r.left + 8, r.top + 34, r.width * 0.46,
          h: 4, color: colors.outlineStrong);
    }

    final aStart = Offset(left.right, h * 0.41);
    final aCtrl = Offset(w * 0.50, h * 0.08);
    final aEnd = Offset(right.left, h * 0.41);
    final topArc = Path()
      ..moveTo(aStart.dx, aStart.dy)
      ..quadraticBezierTo(aCtrl.dx, aCtrl.dy, aEnd.dx, aEnd.dy);
    canvas.drawPath(
      topArc,
      Paint()
        ..color = colors.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    final t1 = reduced ? 0.5 : (phase * 1.4) % 1.0;
    final p1 = _quadBezier(aStart, aCtrl, aEnd, t1);
    canvas.drawCircle(p1, 5.5, Paint()..color = colors.accent);
    if (!reduced) {
      canvas.drawCircle(
        p1,
        10.5 * (1.0 - t1 * 0.4),
        Paint()
          ..color = colors.accent.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }

    final bStart = Offset(right.left, h * 0.59);
    final bCtrl = Offset(w * 0.50, h * 0.91);
    final bEnd = Offset(left.right, h * 0.59);
    final botArc = Path()
      ..moveTo(bStart.dx, bStart.dy)
      ..quadraticBezierTo(bCtrl.dx, bCtrl.dy, bEnd.dx, bEnd.dy);
    canvas.drawPath(
      botArc,
      Paint()
        ..color = colors.infoText
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    final t2 = reduced ? 0.5 : ((phase * 1.4 + 0.5) % 1.0);
    final p2 = _quadBezier(bStart, bCtrl, bEnd, t2);
    canvas.drawCircle(p2, 4.8, Paint()..color = colors.infoText);
  }

  void _paintLock(Canvas canvas, Size size, double phase, double spin) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;
    final cy = h * 0.52;

    if (!reduced) {
      final ripple = (spin / (math.pi * 2)) % 1.0;
      canvas.drawCircle(
        Offset(cx, cy),
        36.0 + ripple * 48.0,
        Paint()
          ..color = colors.accent.withValues(alpha: 1.0 - ripple)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }

    for (var i = 2; i >= 0; i--) {
      final inset = i * 8.5;
      HyperIntroCanvas.paintSurfaceCard(
        canvas,
        Rect.fromLTWH(w * 0.23 + inset, h * 0.16 + inset * 0.8,
            w * 0.54 - inset * 2, h * 0.62 - inset * 1.4),
        colors,
        radius: 10,
      );
    }

    final latch = reduced
        ? 1.0
        : HyperIntroCanvas.easeInOutCubic(
            phase < 0.5 ? phase * 2 : 2 - phase * 2);
    final dropY = -7.0 * (1.0 - latch);
    canvas.drawArc(
      Rect.fromCenter(
          center: Offset(cx, cy - 8 + dropY), width: 38, height: 38),
      math.pi,
      math.pi,
      false,
      Paint()
        ..color = colors.textPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy + 14), width: 58, height: 42),
        const Radius.circular(10),
      ),
      Paint()..color = colors.textPrimary,
    );
    canvas.drawCircle(Offset(cx, cy + 9), 6.5, Paint()..color = colors.accent);
    HyperIntroCanvas.paintBar(canvas, cx - 2.4, cy + 11, 4.8,
        h: 13, color: colors.accent);
  }

  static Offset _quadBezier(Offset a, Offset b, Offset c, double t) {
    final u = 1.0 - t;
    return Offset(
      u * u * a.dx + 2 * u * t * b.dx + t * t * c.dx,
      u * u * a.dy + 2 * u * t * b.dy + t * t * c.dy,
    );
  }

  @override
  bool shouldRepaint(covariant AppIntroHyperPainter old) =>
      old.sceneIndex != sceneIndex ||
      old.t != t ||
      old.reduced != reduced ||
      old.colors != colors;
}

/// Painter for the 4 Atomic Energy tour slides (`formation`, `peek`, `coin`, `costs`).
class EnergyIntroHyperPainter extends CustomPainter {
  const EnergyIntroHyperPainter({
    required this.sceneIndex,
    required this.t,
    required this.reduced,
    required this.colors,
  });

  final int sceneIndex;
  final double t;
  final bool reduced;
  final AtomicColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    HyperIntroCanvas.paintBackgroundGrid(canvas, size, colors);
    final phase = reduced ? 0.78 : (t * 2.0) % 1.0;
    final spin = reduced ? 0.6 : t * math.pi * 4.5;
    switch (sceneIndex) {
      case 0:
        _paintFormation(canvas, size, phase, spin);
      case 1:
        _paintPeek(canvas, size, phase);
      case 2:
        _paintCoinMint(canvas, size, phase, spin);
      case 3:
      default:
        _paintCosts(canvas, size, phase);
    }
  }

  void _paintFormation(Canvas canvas, Size size, double phase, double spin) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.43;
    final scale = math.min(size.width, size.height) / 180.0;

    if (!reduced && phase < 0.50) {
      final k = 1.0 - HyperIntroCanvas.easeInOutCubic(phase / 0.50);
      final baseSpin = phase * math.pi * 5.0;
      final particles = [
        (angle: baseSpin, color: colors.danger),
        (angle: baseSpin + 2.094, color: colors.textPrimary),
        (angle: baseSpin + 4.188, color: colors.infoText),
      ];
      final orbitR = (62.0 * k + 5.0) * scale;
      for (final p in particles) {
        final px = cx + math.cos(p.angle) * orbitR;
        final py = cy + math.sin(p.angle) * orbitR * 0.72;
        canvas.drawArc(
          Rect.fromCenter(
              center: Offset(cx, cy),
              width: orbitR * 1.7,
              height: orbitR * 1.3),
          p.angle - 0.85,
          0.85,
          false,
          Paint()
            ..color = p.color.withValues(alpha: 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6 * scale
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
            Offset(px, py), 9.0 * scale, Paint()..color = p.color);
      }
    } else {
      final after = reduced ? 0.65 : ((phase - 0.50) / 0.50).clamp(0.0, 1.0);
      if (!reduced) {
        canvas.drawCircle(
          Offset(cx, cy),
          (14.0 + HyperIntroCanvas.easeOutCubic(after) * 52.0) * scale,
          Paint()
            ..color = colors.accent.withValues(alpha: (1.0 - after) * 0.7)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5 * scale,
        );
      }
      HyperIntroCanvas.paintOrbitalAtom(
          canvas, Offset(cx, cy), 42.0 * scale, spin, colors);
    }

    // Bottom Energy bar (+20 grant)
    final barW = size.width * 0.54;
    final barX = cx - barW / 2;
    final barY = size.height * 0.81;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(barX, barY, barW, 8), const Radius.circular(4)),
      Paint()..color = colors.surface,
    );
    final fillFrac = reduced
        ? 0.78
        : phase < 0.5
            ? 0.28
            : 0.28 + 0.72 * HyperIntroCanvas.easeOutCubic((phase - 0.5) / 0.35);
    HyperIntroCanvas.paintBar(
      canvas,
      barX,
      barY,
      math.max(10.0, barW * fillFrac),
      h: 8,
      color: colors.accent,
    );
  }

  void _paintPeek(Canvas canvas, Size size, double phase) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;

    HyperIntroCanvas.paintSurfaceCard(
      canvas,
      Rect.fromLTWH(w * 0.14, h * 0.10, w * 0.72, 34),
      colors,
      radius: 17,
    );
    HyperIntroCanvas.paintBar(canvas, w * 0.21, h * 0.10 + 13, 52,
        h: 8, color: colors.textPrimary);

    final sx = w * 0.76;
    final sy = h * 0.10 + 17;
    canvas.drawCircle(
        Offset(sx, sy), 12, Paint()..color = colors.outlineStrong);
    canvas.drawCircle(Offset(sx, sy), 5, Paint()..color = colors.accent);

    if (!reduced && phase < 0.42) {
      final rp = phase / 0.42;
      canvas.drawCircle(
        Offset(sx, sy),
        12 + rp * 18,
        Paint()
          ..color = colors.accent.withValues(alpha: 1.0 - rp)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
    }

    final cardScale = reduced
        ? 1.0
        : phase < 0.25
            ? HyperIntroCanvas.easeOutCubic(phase / 0.25)
            : (phase > 0.85 ? 1.0 - (phase - 0.85) / 0.15 : 1.0);
    canvas.save();
    canvas.translate(cx, h * 0.61);
    canvas.scale(0.84 + 0.16 * cardScale);
    final cw = w * 0.64;
    final ch = h * 0.48;
    HyperIntroCanvas.paintSurfaceCard(
      canvas,
      Rect.fromCenter(center: Offset.zero, width: cw, height: ch),
      colors,
      accent: true,
      radius: 14,
      borderWidth: 1.8,
    );
    canvas.drawCircle(
        Offset(-cw / 2 + 22, -ch * 0.18), 8, Paint()..color = colors.accent);
    HyperIntroCanvas.paintBar(canvas, -cw / 2 + 38, -ch * 0.18 - 4, cw * 0.36,
        h: 8, color: colors.textPrimary);
    HyperIntroCanvas.paintBar(canvas, -cw / 2 + 16, 2, cw - 32,
        h: 6, color: colors.outline);
    HyperIntroCanvas.paintBar(canvas, -cw / 2 + 16, 2, (cw - 32) * 0.72,
        h: 6, color: colors.accent);
    canvas.drawCircle(
        Offset(-cw / 2 + 22, ch * 0.22), 8, Paint()..color = colors.infoText);
    HyperIntroCanvas.paintBar(canvas, -cw / 2 + 38, ch * 0.22 - 3.5, cw * 0.26,
        h: 7, color: colors.textSecondary);
    canvas.restore();
  }

  void _paintCoinMint(Canvas canvas, Size size, double phase, double spin) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.48;
    final scale = math.min(size.width, size.height) / 180.0;

    if (!reduced && phase < 0.44) {
      final k = 1.0 - HyperIntroCanvas.easeInOutCubic(phase / 0.44);
      HyperIntroCanvas.paintOrbitalAtom(canvas, Offset(cx, cy),
          45.0 * (0.35 + 0.65 * k) * scale, spin, colors);
      canvas.drawCircle(
        Offset(cx, cy),
        (48.0 * k + 18.0) * scale,
        Paint()
          ..color = colors.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * scale,
      );
    } else {
      final after = reduced ? 0.55 : ((phase - 0.44) / 0.56).clamp(0.0, 1.0);
      final pop = reduced
          ? 1.0
          : HyperIntroCanvas.easeOutCubic((after * 2.2).clamp(0.0, 1.0));
      final r = 36.0 * (0.7 + 0.3 * pop) * scale;
      if (!reduced) {
        canvas.drawCircle(
          Offset(cx, cy),
          r + after * 26.0 * scale,
          Paint()
            ..color = colors.accent.withValues(alpha: 1.0 - after)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5 * scale,
        );
      }
      canvas.drawCircle(
        Offset(cx + 3 * scale, cy + 4 * scale),
        r,
        Paint()..color = AtomicPalette.orange700,
      );
      canvas.drawCircle(Offset(cx, cy), r, Paint()..color = colors.accent);
      canvas.drawCircle(
          Offset(cx, cy), r * 0.74, Paint()..color = AtomicPalette.gray900);
      HyperIntroCanvas.paintOrbitalAtom(
        canvas,
        Offset(cx, cy),
        r * 0.52,
        spin,
        AtomicColors.dark,
      );
    }
  }

  void _paintCosts(Canvas canvas, Size size, double phase) {
    final lx = size.width * 0.14;
    final rx = size.width * 0.86;
    final span = rx - lx;

    // Row 1: Automatic hourly (-5)
    final y1 = size.height * 0.36;
    HyperIntroCanvas.paintBar(canvas, lx, y1 - 2.5, span,
        h: 5, color: colors.outlineStrong);
    final t1 = reduced ? 0.38 : (phase * 0.8) % 1.0;
    final x1 = lx + span * t1;
    canvas.drawCircle(Offset(x1, y1), 9, Paint()..color = colors.infoText);
    HyperIntroCanvas.paintBar(canvas, lx, y1 - 18, span * 0.42,
        h: 5, color: colors.textSecondary);

    // Row 2: Instant sync (-10)
    final y2 = size.height * 0.65;
    HyperIntroCanvas.paintBar(canvas, lx, y2 - 2.5, span,
        h: 5, color: colors.outlineStrong);
    final t2 = reduced ? 0.72 : (phase * 2.0) % 1.0;
    final x2 = lx + span * t2;
    final trail = math.min(34.0, x2 - lx);
    if (trail > 4) {
      HyperIntroCanvas.paintBar(
        canvas,
        x2 - trail,
        y2 - 3.5,
        trail,
        h: 7,
        color: colors.accent.withValues(alpha: 0.4),
      );
    }
    canvas.drawCircle(Offset(x2, y2), 10, Paint()..color = colors.accent);
    HyperIntroCanvas.paintBar(canvas, lx, y2 - 18, span * 0.50,
        h: 5, color: colors.accentText);
  }

  @override
  bool shouldRepaint(covariant EnergyIntroHyperPainter old) =>
      old.sceneIndex != sceneIndex ||
      old.t != t ||
      old.reduced != reduced ||
      old.colors != colors;
}
