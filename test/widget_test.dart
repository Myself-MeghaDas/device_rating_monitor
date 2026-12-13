import 'package:device_rating_monitor/main.dart';
import 'package:device_rating_monitor/models/sensor_reading.dart';
import 'package:device_rating_monitor/widgets/sensor_line_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('MonitoringDashboard renders summary KPIs and 15 device cards', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const DeviceMonitorApp(autoStart: false));
    await tester.pump();

    expect(find.text('IoT Field Device Monitor'), findsOneWidget);
    expect(find.text('TOTAL DEVICES'), findsOneWidget);
    expect(find.text('15'), findsWidgets);

    // Verify first device is visible and DEVICE_15 appears on scroll
    expect(find.text('DEVICE_01'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('DEVICE_15'),
      300,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('DEVICE_15'), findsOneWidget);
  });

  testWidgets('MonitoringDashboard renders without overflow on narrow 360px screen', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const DeviceMonitorApp(autoStart: false));
    await tester.pump();

    expect(find.text('IoT Field Device Monitor'), findsOneWidget);
    expect(find.text('DEVICE_01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('buildContiguousSegments splits readings into separate segments across gaps', () {
    final base = DateTime.utc(2026, 12, 11, 12, 0, 0);
    SensorReading r(int seq) => SensorReading(
          deviceId: 'DEVICE_01',
          sequenceNumber: seq,
          deviceTimestamp: base.add(Duration(milliseconds: seq * 20)),
          sensorValue: 50.0,
        );

    final segments = buildContiguousSegments([
      r(100),
      r(101),
      r(102),
      r(107),
      r(108),
    ]);

    expect(segments.length, 2);
    expect(segments[0].map((e) => e.sequenceNumber).toList(), [100, 101, 102]);
    expect(segments[1].map((e) => e.sequenceNumber).toList(), [107, 108]);
  });
}
