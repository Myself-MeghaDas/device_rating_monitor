import 'package:flutter/material.dart';

import '../models/sensor_reading.dart';

/// Groups chronologically ordered [readings] into contiguous sequence segments.
///
/// Any break in `sequenceNumber` (`curr.sequenceNumber != prev.sequenceNumber + 1`)
/// starts a new segment so missing intervals are never connected by a line.
List<List<SensorReading>> buildContiguousSegments(
  List<SensorReading> readings,
) {
  if (readings.isEmpty) return const [];

  final segments = <List<SensorReading>>[];
  var current = <SensorReading>[readings.first];

  for (var i = 1; i < readings.length; i++) {
    final prev = readings[i - 1];
    final curr = readings[i];
    if (curr.sequenceNumber == prev.sequenceNumber + 1) {
      current.add(curr);
    } else {
      segments.add(current);
      current = <SensorReading>[curr];
    }
  }
  segments.add(current);
  return segments;
}

/// Real-time time-series line chart rendered via [CustomPainter].
///
/// Maps X positions strictly from [SensorReading.deviceTimestamp] and leaves
/// visible gaps whenever sequence numbers are missing.
class SensorLineChart extends StatelessWidget {
  const SensorLineChart({
    super.key,
    required this.readings,
    required this.windowStart,
    required this.windowEnd,
    required this.isOnline,
    this.minValue = 0.0,
    this.maxValue = 100.0,
  });

  final List<SensorReading> readings;
  final DateTime? windowStart;
  final DateTime? windowEnd;
  final bool isOnline;
  final double minValue;
  final double maxValue;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: SensorLineChartPainter(
          readings: readings,
          windowStart: windowStart,
          windowEnd: windowEnd,
          lineColor: isOnline
              ? const Color(0xFF38BDF8)
              : const Color(0xFFF59E0B),
          minValue: minValue,
          maxValue: maxValue,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// CustomPainter that draws contiguous sequence segments without connecting
/// across missing sequence gaps.
class SensorLineChartPainter extends CustomPainter {
  SensorLineChartPainter({
    required this.readings,
    required this.windowStart,
    required this.windowEnd,
    required this.lineColor,
    this.minValue = 0.0,
    this.maxValue = 100.0,
  });

  final List<SensorReading> readings;
  final DateTime? windowStart;
  final DateTime? windowEnd;
  final Color lineColor;
  final double minValue;
  final double maxValue;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    // Draw subtle horizontal reference gridlines (25%, 50%, 75%).
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.07)
      ..strokeWidth = 1.0;
    for (final fraction in const [0.25, 0.5, 0.75]) {
      final y = size.height * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (readings.isEmpty || windowStart == null || windowEnd == null) {
      return;
    }

    final startUs = windowStart!.microsecondsSinceEpoch;
    final endUs = windowEnd!.microsecondsSinceEpoch;
    final spanUs = (endUs - startUs).clamp(1, 1 << 62);
    final valueSpan = (maxValue - minValue).abs() < 1e-6 ? 1.0 : (maxValue - minValue);

    Offset toOffset(SensorReading r) {
      final xRatio =
          ((r.deviceTimestamp.microsecondsSinceEpoch - startUs) / spanUs)
              .clamp(0.0, 1.0);
      final yRatio =
          ((r.sensorValue - minValue) / valueSpan).clamp(0.0, 1.0);
      return Offset(
        xRatio * size.width,
        size.height - (yRatio * size.height),
      );
    }

    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final dotPaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.fill;

    final segments = buildContiguousSegments(readings);
    for (final segment in segments) {
      if (segment.length == 1) {
        canvas.drawCircle(toOffset(segment.first), 2.2, dotPaint);
        continue;
      }

      final path = Path();
      final firstPoint = toOffset(segment.first);
      path.moveTo(firstPoint.dx, firstPoint.dy);
      for (var i = 1; i < segment.length; i++) {
        final pt = toOffset(segment[i]);
        path.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(path, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant SensorLineChartPainter oldDelegate) {
    return !identical(oldDelegate.readings, readings) ||
        oldDelegate.windowStart != windowStart ||
        oldDelegate.windowEnd != windowEnd ||
        oldDelegate.lineColor != lineColor;
  }
}

