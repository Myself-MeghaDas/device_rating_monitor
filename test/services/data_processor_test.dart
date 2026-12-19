import 'package:device_rating_monitor/models/device_model.dart';
import 'package:device_rating_monitor/models/sensor_reading.dart';
import 'package:device_rating_monitor/services/data_processor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final baseTime = DateTime.utc(2026, 12, 11, 12, 0, 0);

  SensorReading makeReading(
    int seq, {
    String deviceId = 'DEVICE_01',
    double? value,
  }) {
    return SensorReading(
      deviceId: deviceId,
      sequenceNumber: seq,
      deviceTimestamp: baseTime.add(Duration(milliseconds: seq * 20)),
      sensorValue: value ?? (40.0 + seq),
    );
  }

  group('DataProcessor - Ordering, Deduplication & Bounded History', () {
    test(
      'stamps receivedTimestamp while preserving immutable deviceTimestamp',
      () {
        var arrivalClock = baseTime.add(const Duration(seconds: 5));
        final processor = DataProcessor(
          deviceIds: const ['DEVICE_01'],
          nowProvider: () => arrivalClock,
        );

        final reading = makeReading(1);
        final result = processor.ingest(reading);
        expect(result, IngestResult.accepted);

        final snapshot = processor.buildDeviceSnapshot(
          'DEVICE_01',
          status: DeviceStatus.online,
          bufferedCount: 0,
        );

        expect(
          snapshot.latestReading!.deviceTimestamp,
          reading.deviceTimestamp,
        );
        expect(snapshot.latestReading!.receivedTimestamp, arrivalClock);
        expect(snapshot.processedCount, 1);
      },
    );

    test(
      'rejects duplicate sequence numbers without overwriting existing data',
      () {
        final processor = DataProcessor(deviceIds: const ['DEVICE_01']);

        expect(
          processor.ingest(makeReading(1, value: 55.0)),
          IngestResult.accepted,
        );
        expect(
          processor.ingest(makeReading(1, value: 99.0)),
          IngestResult.duplicate,
        );

        final snapshot = processor.buildDeviceSnapshot(
          'DEVICE_01',
          status: DeviceStatus.online,
          bufferedCount: 0,
        );

        expect(snapshot.readings.length, 1);
        expect(snapshot.readings.first.sensorValue, 55.0);
        expect(snapshot.processedCount, 1);
        expect(snapshot.duplicateCount, 1);
      },
    );

    test('inserts out-of-order backlog readings chronologically without overwriting newer latestReading', () {
      final processor = DataProcessor(deviceIds: const ['DEVICE_01']);

      // Live readings 10 and 11 arrive first; 5, 6 arrive later as delayed backlog
      processor.ingest(makeReading(10, value: 60.0));
      processor.ingest(makeReading(11, value: 61.0));
      processor.ingest(makeReading(5, value: 55.0));
      processor.ingest(makeReading(6, value: 56.0));

      final snapshot = processor.buildDeviceSnapshot(
        'DEVICE_01',
        status: DeviceStatus.online,
        bufferedCount: 0,
      );

      expect(snapshot.readings.map((r) => r.sequenceNumber).toList(), [
        5,
        6,
        10,
        11,
      ]);
      expect(snapshot.latestReading!.sequenceNumber, 11);
      expect(snapshot.latestReading!.sensorValue, 61.0);
    });

    test('enforces bounded time-based history window', () {
      final processor = DataProcessor(
        deviceIds: const ['DEVICE_01'],
        historyWindow: const Duration(milliseconds: 100), // 5 slots @ 20 ms
      );

      for (var seq = 1; seq <= 12; seq++) {
        processor.ingest(makeReading(seq));
      }

      final snapshot = processor.buildDeviceSnapshot(
        'DEVICE_01',
        status: DeviceStatus.online,
        bufferedCount: 0,
      );

      // Latest is seq 12 (240 ms). Cutoff = 240 - 100 = 140 ms (seq 7).
      expect(snapshot.readings.first.sequenceNumber, 7);
      expect(snapshot.readings.last.sequenceNumber, 12);
      expect(snapshot.readings.length, 6);
      expect(snapshot.processedCount, 12);
    });
  });

  group('DataProcessor - Missing Sequence Detection & Gap Healing', () {
    test(
      'detects 103-106 as unresolved gaps for input 100, 101, 102, 107, 108',
      () {
        final processor = DataProcessor(deviceIds: const ['DEVICE_01']);

        for (final seq in [100, 101, 102, 107, 108]) {
          processor.ingest(makeReading(seq));
        }

        final snapshot = processor.buildDeviceSnapshot(
          'DEVICE_01',
          status: DeviceStatus.online,
          bufferedCount: 0,
        );

        expect(snapshot.unresolvedMissingCount, 4);
        expect(snapshot.unresolvedMissingSequences, {103, 104, 105, 106});
        expect(snapshot.readings.map((r) => r.sequenceNumber).toList(), [
          100,
          101,
          102,
          107,
          108,
        ]);
      },
    );

    test(
      'heals unresolved gaps when delayed readings 103-106 arrive later',
      () {
        final processor = DataProcessor(deviceIds: const ['DEVICE_01']);

        for (final seq in [100, 101, 102, 107, 108]) {
          processor.ingest(makeReading(seq));
        }

        // Partial healing: 104 and 105 arrive out of order
        expect(processor.ingest(makeReading(105)), IngestResult.healedGap);
        expect(processor.ingest(makeReading(104)), IngestResult.healedGap);

        var snapshot = processor.buildDeviceSnapshot(
          'DEVICE_01',
          status: DeviceStatus.online,
          bufferedCount: 0,
        );
        expect(snapshot.unresolvedMissingSequences, {103, 106});
        expect(snapshot.unresolvedMissingCount, 2);

        // Remaining 103 and 106 arrive -> gap completely healed
        expect(processor.ingest(makeReading(103)), IngestResult.healedGap);
        expect(processor.ingest(makeReading(106)), IngestResult.healedGap);

        snapshot = processor.buildDeviceSnapshot(
          'DEVICE_01',
          status: DeviceStatus.online,
          bufferedCount: 0,
        );
        expect(snapshot.unresolvedMissingCount, 0);
        expect(snapshot.unresolvedMissingSequences, isEmpty);
        expect(snapshot.readings.map((r) => r.sequenceNumber).toList(), [
          100,
          101,
          102,
          103,
          104,
          105,
          106,
          107,
          108,
        ]);
      },
    );

    test('markPermanentlyLost prevents late or duplicate readings from filling the gap', () {
      final processor = DataProcessor(deviceIds: const ['DEVICE_01']);

      processor.ingest(makeReading(1));
      processor.ingest(makeReading(2));

      // Permanently lose sequence 3..12
      for (var seq = 3; seq <= 12; seq++) {
        processor.markPermanentlyLost('DEVICE_01', seq);
      }

      processor.ingest(makeReading(13));
      processor.ingest(makeReading(14));

      // Even if a late or duplicate reading arrives for seq 5, it is rejected
      expect(processor.ingest(makeReading(5)), IngestResult.duplicate);

      final snapshot = processor.buildDeviceSnapshot(
        'DEVICE_01',
        status: DeviceStatus.online,
        bufferedCount: 0,
      );
      expect(snapshot.unresolvedMissingCount, 10);
      expect(snapshot.readings.map((r) => r.sequenceNumber).toList(), [
        1,
        2,
        13,
        14,
      ]);
    });

    test('duplicate late reading does not overwrite healed gap or change latestReading', () {
      final processor = DataProcessor(deviceIds: const ['DEVICE_01']);

      for (final seq in [10, 11, 14]) {
        processor.ingest(makeReading(seq, value: 40.0 + seq));
      }

      // Late seq 12 heals part of the gap with original value 52.0
      expect(
        processor.ingest(makeReading(12, value: 52.0)),
        IngestResult.healedGap,
      );

      // Duplicate late seq 12 with different value 99.0 must be rejected
      expect(
        processor.ingest(makeReading(12, value: 99.0)),
        IngestResult.duplicate,
      );

      final snapshot = processor.buildDeviceSnapshot(
        'DEVICE_01',
        status: DeviceStatus.online,
        bufferedCount: 0,
      );
      expect(snapshot.unresolvedMissingSequences, {13});
      expect(snapshot.unresolvedMissingCount, 1);
      expect(snapshot.duplicateCount, 1);
      expect(snapshot.latestReading!.sequenceNumber, 14);
      final healed = snapshot.readings.firstWhere(
        (r) => r.sequenceNumber == 12,
      );
      expect(healed.sensorValue, 52.0);
    });

    test('subsequent readings and multiple late arrivals never heal permanently lost sequences', () {
      final processor = DataProcessor(deviceIds: const ['DEVICE_01']);

      processor.ingest(makeReading(1));
      for (var seq = 2; seq <= 5; seq++) {
        processor.markPermanentlyLost('DEVICE_01', seq);
      }

      // Subsequent readings arrive normally
      processor.ingest(makeReading(6));
      processor.ingest(makeReading(7));

      // Attempt late arrivals for all permanently lost sequences
      for (var seq = 2; seq <= 5; seq++) {
        expect(processor.ingest(makeReading(seq)), IngestResult.duplicate);
      }

      final snapshot = processor.buildDeviceSnapshot(
        'DEVICE_01',
        status: DeviceStatus.online,
        bufferedCount: 0,
        permanentlyLostCount: 4,
      );
      expect(snapshot.permanentlyLostCount, 4);
      expect(snapshot.unresolvedMissingCount, 4);
      expect(snapshot.unresolvedMissingSequences, {2, 3, 4, 5});
      expect(snapshot.readings.map((r) => r.sequenceNumber).toList(), [
        1,
        6,
        7,
      ]);
      expect(snapshot.latestReading!.sequenceNumber, 7);
    });
  });
}
