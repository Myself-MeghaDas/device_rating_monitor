import 'package:device_rating_monitor/models/sensor_reading.dart';
import 'package:device_rating_monitor/services/device_simulator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeviceSimulator', () {
    test('creates exactly 15 devices named DEVICE_01 through DEVICE_15', () async {
      final simulator = DeviceSimulator();
      addTearDown(simulator.dispose);

      expect(simulator.deviceIds.length, 15);
      expect(simulator.deviceIds.first, 'DEVICE_01');
      expect(simulator.deviceIds.last, 'DEVICE_15');
    });

    test('generates 50 readings/sec per device (750/sec total) with monotonic sequences', () async {
      final anchor = DateTime.utc(2026, 12, 11, 12, 0, 0);
      final simulator = DeviceSimulator(nowProvider: () => anchor);
      addTearDown(simulator.dispose);

      final received = <SensorReading>[];
      final sub = simulator.readings.listen(received.add);
      addTearDown(sub.cancel);

      // 50 slots * 20 ms = 1000 ms (1 full second)
      simulator.emitSlotsForTesting(50, startTime: anchor);
      await Future<void>.delayed(Duration.zero);

      expect(received.length, 750);

      // Verify each device got exactly 50 readings with sequence 1..50
      final byDevice = <String, List<SensorReading>>{};
      for (final r in received) {
        byDevice.putIfAbsent(r.deviceId, () => []).add(r);
      }

      expect(byDevice.length, 15);
      for (final deviceId in simulator.deviceIds) {
        final list = byDevice[deviceId]!;
        expect(list.length, 50);
        for (var i = 0; i < list.length; i++) {
          expect(list[i].sequenceNumber, i + 1);
          expect(
            list[i].deviceTimestamp,
            anchor.add(Duration(milliseconds: (i + 1) * 20)),
          );
          expect(list[i].receivedTimestamp, isNull);
          expect(list[i].sensorValue, inInclusiveRange(0.0, 100.0));
        }
      }
    });

    test('handles scheduling delay without losing sequence numbers or creating duplicates', () async {
      final anchor = DateTime.utc(2026, 12, 11, 12, 0, 0);
      final simulator = DeviceSimulator(nowProvider: () => anchor);
      addTearDown(simulator.dispose);

      // Simulate a delayed timer callback firing at 100 ms (5 slots due at once)
      final burst = simulator.processElapsedForTesting(
        const Duration(milliseconds: 100),
        startTime: anchor,
      );

      expect(burst.length, 15 * 5);

      final device1 = burst.where((r) => r.deviceId == 'DEVICE_01').toList();
      expect(device1.map((r) => r.sequenceNumber).toList(), [1, 2, 3, 4, 5]);
      expect(
        device1.last.deviceTimestamp,
        anchor.add(const Duration(milliseconds: 100)),
      );

      // Calling again with same elapsed emits nothing (no duplicates)
      final duplicateTick = simulator.processElapsedForTesting(
        const Duration(milliseconds: 100),
        startTime: anchor,
      );
      expect(duplicateTick, isEmpty);
    });

    test('reset clears sequence numbers and restarts from 1', () async {
      final simulator = DeviceSimulator();
      addTearDown(simulator.dispose);

      simulator.emitSlotsForTesting(3);
      simulator.reset();
      final afterReset = simulator.emitSlotsForTesting(1);

      expect(afterReset.length, 15);
      expect(afterReset.every((r) => r.sequenceNumber == 1), isTrue);
    });
  });
}

