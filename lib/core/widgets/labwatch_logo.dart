import 'dart:math' as math;

import 'package:flutter/material.dart';

/// LabWatch brand mark: a clean laboratory flask with a monitoring signal.
/// Drawn with theme-aware colors so it remains clear on light and dark
/// surfaces and at small navigation sizes.
class LabWatchMark extends StatelessWidget {
  const LabWatchMark({super.key, this.size = 40, this.rounded = true});

  final double size;
  final bool rounded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = isDark ? scheme.primary : const Color(0xFF0B1F45);
    final foreground = isDark ? scheme.onPrimary : Colors.white;
    final accent = isDark ? const Color(0xFFDBEAFE) : const Color(0xFF93C5FD);

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _MarkPainter(
          background: background,
          foreground: foreground,
          accent: accent,
          rounded: rounded,
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({
    required this.background,
    required this.foreground,
    required this.accent,
    required this.rounded,
  });

  final Color background;
  final Color foreground;
  final Color accent;
  final bool rounded;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final radius = Radius.circular(rounded ? s * 0.24 : s * 0.12);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & Size(s, s), radius),
      Paint()..color = background,
    );

    final strokeWidth = (s * 0.062).clamp(1.6, 4.0);
    final stroke = Paint()
      ..color = foreground
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Centered flask silhouette: simple, balanced, and recognizable at small sizes.
    final left = s * 0.33;
    final right = s * 0.67;
    final neckTop = s * 0.24;
    final neckBottom = s * 0.40;
    final shoulderY = s * 0.50;
    final baseY = s * 0.76;
    final bottomRadius = s * 0.10;

    final flask = Path()
      ..moveTo(left, neckTop)
      ..lineTo(right, neckTop)
      ..lineTo(right, neckBottom)
      ..lineTo(right, shoulderY)
      ..lineTo(s * 0.74, s * 0.66)
      ..arcToPoint(
        Offset(s * 0.62, baseY),
        radius: Radius.circular(bottomRadius),
        clockwise: true,
      )
      ..lineTo(s * 0.38, baseY)
      ..arcToPoint(
        Offset(s * 0.26, s * 0.66),
        radius: Radius.circular(bottomRadius),
        clockwise: true,
      )
      ..lineTo(left, shoulderY)
      ..lineTo(left, neckBottom)
      ..close();
    canvas.drawPath(flask, stroke);

    // Neck opening detail for clarity without adding visual noise.
    canvas.drawLine(
      Offset(left + strokeWidth * 0.15, neckTop),
      Offset(right - strokeWidth * 0.15, neckTop),
      stroke,
    );

    // Subtle liquid level indicating monitoring/sample state.
    final levelPaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.048).clamp(1.4, 3.0)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(s * 0.365, s * 0.60),
      Offset(s * 0.635, s * 0.60),
      levelPaint,
    );

    // Monitoring signal arcs: placed with clear spacing from the flask.
    final signalPaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.042).clamp(1.3, 2.8)
      ..strokeCap = StrokeCap.round;
    final signalCenter = Offset(s * 0.72, s * 0.31);
    for (final radius in [s * 0.075, s * 0.135]) {
      canvas.drawArc(
        Rect.fromCircle(center: signalCenter, radius: radius),
        -math.pi / 2.6,
        math.pi / 1.3,
        false,
        signalPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MarkPainter oldDelegate) =>
      oldDelegate.background != background ||
      oldDelegate.foreground != foreground ||
      oldDelegate.accent != accent ||
      oldDelegate.rounded != rounded;
}

/// Primary logo: mark + "Lab Watch" wordmark.
class LabWatchLogo extends StatelessWidget {
  const LabWatchLogo({
    super.key,
    this.markSize = 40,
    this.showWordmark = true,
    this.compact = false,
  });

  final double markSize;
  final bool showWordmark;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mark = LabWatchMark(size: markSize);
    if (!showWordmark) return mark;

    final titleStyle =
        (compact ? theme.textTheme.titleMedium : theme.textTheme.titleLarge)
            ?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
      height: 1.1,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        SizedBox(width: compact ? 10 : 12),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Lab Watch',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: titleStyle,
              ),
              if (!compact) ...[
                const SizedBox(height: 2),
                Text(
                  'Laboratory monitoring',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    letterSpacing: 0.1,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
