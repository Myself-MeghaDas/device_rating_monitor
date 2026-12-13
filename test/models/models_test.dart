import 'package:device_rating_monitor/models/device_model.dart';
import 'package:device_rating_monitor/models/sensor_reading.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SensorReading', () {
    test('preserves immutable deviceTimestamp when stamping receivedTimestamp', () {
      final deviceTs = DateTime.utc(2026, 12, 11, 10, 0, 0, 0);
      final receivedTs = DateTime.utc(2026, 12, 11, 10, 0, 3, 250);

      final generated = SensorReading(
        deviceId: 'DEVICE_01',
        sequenceNumber: 42,
        deviceTimestamp: deviceTs,
        sensorValue: 64.5,
      );

      expect(generated.receivedTimestamp, isNull);

      final processed = generated.stampReceived(receivedTs);
      expect(processed.deviceTimestamp, deviceTs);
      expect(processed.receivedTimestamp, receivedTs);
      expect(processed.deviceId, 'DEVICE_01');
      expect(processed.sequenceNumber, 42);
      expect(processed.sensorValue, 64.5);
      expect(generated.receivedTimestamp, isNull);
    });
  });

  group('DeviceSnapshot & DashboardSummarySnapshot', () {
    test('DeviceSnapshot.initial sets expected defaults and unmodifiable collections', () {
      final snapshot = DeviceSnapshot.initial('DEVICE_01');

      expect(snapshot.deviceId, 'DEVICE_01');
      expect(snapshot.status, DeviceStatus.online);
      expect(snapshot.isOnline, isTrue);
      expect(snapshot.isOffline, isFalse);
      expect(snapshot.latestReading, isNull);
      expect(snapshot.bufferedCount, 0);
      expect(snapshot.processedCount, 0);
      expect(snapshot.unresolvedMissingCount, 0);
      expect(snapshot.readings, isEmpty);
      expect(
        () => snapshot.readings.add(
          SensorReading(
            deviceId: 'DEVICE_01',
            sequenceNumber: 1,
            deviceTimestamp: DateTime.now(),
            sensorValue: 50,
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('DashboardSummarySnapshot value equality works for Selector', () {
      const a = DashboardSummarySnapshot(
        totalDevices: 15,
        onlineCount: 14,
        offlineCount: 1,
        totalProcessed: 1500,
        totalBuffered: 50,
        totalUnresolvedMissing: 2,
        isRunning: true,
      );
      const b = DashboardSummarySnapshot(
        totalDevices: 15,
        onlineCount: 14,
        offlineCount: 1,
        totalProcessed: 1500,
        totalBuffered: 50,
        totalUnresolvedMissing: 2,
        isRunning: true,
      );
      const c = DashboardSummarySnapshot(
        totalDevices: 15,
        onlineCount: 13,
        offlineCount: 2,
        totalProcessed: 1500,
        totalBuffered: 50,
        totalUnresolvedMissing: 2,
        isRunning: true,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });
}

