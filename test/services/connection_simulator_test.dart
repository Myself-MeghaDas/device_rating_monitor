import 'dart:async';
import 'dart:math' as math;

import 'package:device_rating_monitor/models/device_model.dart';
import 'package:device_rating_monitor/models/sensor_reading.dart';
import 'package:device_rating_monitor/services/connection_simulator.dart';
import 'package:device_rating_monitor/services/data_processor.dart';
import 'package:device_rating_monitor/services/device_simulator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ConnectionSimulator', () {
    test('buffers readings while device is offline and flushes backlog on reconnect', () async {
      final simulator = DeviceSimulator();
      addTearDown(simulator.dispose);

      final delivered = <SensorReading>[];
      final connection = ConnectionSimulator(
        deviceIds: simulator.deviceIds,
        onDeliverReading: delivered.add,
        autoDisconnectEnabled: false,
      );
      addTearDown(connection.dispose);

      final sub = simulator.readings.listen(connection.handleGeneratedReading);
      addTearDown(sub.cancel);

      // Slot 1: all 15 devices online -> 15 delivered immediately
      simulator.emitSlotsForTesting(1);
      await Future<void>.delayed(Duration.zero);
      expect(delivered.length, 15);
      expect(connection.totalBufferedCount, 0);

      // Take DEVICE_03 offline; other 14 stay online
      connection.setDeviceOnline('DEVICE_03', false);
      expect(connection.statusOf('DEVICE_03'), DeviceStatus.offline);
      expect(connection.statusOf('DEVICE_01'), DeviceStatus.online);

      // Emit 10 slots (200 ms): 14 online devices * 10 = 140 delivered;
      // DEVICE_03 buffers 10 readings in its backlog.
      simulator.emitSlotsForTesting(10);
      await Future<void>.delayed(Duration.zero);

      expect(delivered.length, 15 + 140);
      expect(connection.bufferedCountOf('DEVICE_03'), 10);
      expect(connection.totalBufferedCount, 10);

      // Reconnect DEVICE_03: all 10 buffered readings flush automatically
      connection.setDeviceOnline('DEVICE_03', true, manualOverride: false);
      expect(connection.statusOf('DEVICE_03'), DeviceStatus.online);
      expect(connection.bufferedCountOf('DEVICE_03'), 0);
      expect(delivered.length, 15 + 150);

      final device3Delivered = delivered
          .where((r) => r.deviceId == 'DEVICE_03')
          .map((r) => r.sequenceNumber)
          .toList();
      expect(device3Delivered, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
    });

    test('independent connectivity: multiple devices can be offline simultaneously', () async {
      final simulator = DeviceSimulator();
      addTearDown(simulator.dispose);

      final delivered = <SensorReading>[];
      final connection = ConnectionSimulator(
        deviceIds: simulator.deviceIds,
        onDeliverReading: delivered.add,
        autoDisconnectEnabled: false,
      );
      addTearDown(connection.dispose);

      final sub = simulator.readings.listen(connection.handleGeneratedReading);
      addTearDown(sub.cancel);

      connection.setDeviceOnline('DEVICE_01', false);
      connection.setDeviceOnline('DEVICE_07', false);

      simulator.emitSlotsForTesting(5);
      await Future<void>.delayed(Duration.zero);

      expect(connection.bufferedCountOf('DEVICE_01'), 5);
      expect(connection.bufferedCountOf('DEVICE_07'), 5);
      expect(connection.bufferedCountOf('DEVICE_02'), 0);
      expect(delivered.length, 13 * 5);

      // Reconnect only DEVICE_01
      connection.setDeviceOnline('DEVICE_01', true);
      expect(connection.bufferedCountOf('DEVICE_01'), 0);
      expect(connection.bufferedCountOf('DEVICE_07'), 5);
      expect(delivered.length, 14 * 5);
    });

    test('injectDropNext drops specified readings for gap testing', () async {
      final simulator = DeviceSimulator();
      addTearDown(simulator.dispose);

      final delivered = <SensorReading>[];
      final connection = ConnectionSimulator(
        deviceIds: simulator.deviceIds,
        onDeliverReading: delivered.add,
        autoDisconnectEnabled: false,
      );
      addTearDown(connection.dispose);

      final sub = simulator.readings.listen(connection.handleGeneratedReading);
      addTearDown(sub.cancel);

      simulator.emitSlotsForTesting(2); // seq 1, 2
      await Future<void>.delayed(Duration.zero);

      connection.injectDropNext('DEVICE_05', count: 3); // drops seq 3, 4, 5
      simulator.emitSlotsForTesting(5); // seq 3, 4, 5, 6, 7
      await Future<void>.delayed(Duration.zero);

      final seqs = delivered
          .where((r) => r.deviceId == 'DEVICE_05')
          .map((r) => r.sequenceNumber)
          .toList();
      expect(seqs, [1, 2, 6, 7]);
    });

    test('random disconnection transitions offline then back online', () async {
      final transitions = <DeviceStatus>[];
      final reconnected = Completer<void>();
      late final ConnectionSimulator connection;
      connection = ConnectionSimulator(
        deviceIds: const ['DEVICE_01'],
        onDeliverReading: (_) {},
        autoDisconnectEnabled: true,
        onStateChanged: (id) {
          final status = connection.statusOf(id);
          transitions.add(status);
          if (transitions.length == 2 && !reconnected.isCompleted) {
            reconnected.complete();
          }
        },
        minOnlineInterval: const Duration(milliseconds: 20),
        maxOnlineInterval: const Duration(milliseconds: 30),
        minDisconnectDuration: const Duration(milliseconds: 50),
        maxDisconnectDuration: const Duration(milliseconds: 80),
        random: math.Random(42),
      );
      addTearDown(connection.dispose);

      connection.start();
      expect(connection.statusOf('DEVICE_01'), DeviceStatus.online);

      await reconnected.future.timeout(const Duration(seconds: 2));
      expect(transitions.take(2).toList(), [
        DeviceStatus.offline,
        DeviceStatus.online,
      ]);
    });

    test('autoDisconnectEnabled and autoSyncOnReconnect default to true', () {
      final connection = ConnectionSimulator(
        deviceIds: const ['DEVICE_01'],
        onDeliverReading: (_) {},
      );
      addTearDown(connection.dispose);

      expect(connection.autoDisconnectEnabled, isTrue);
      expect(connection.autoSyncOnReconnect, isTrue);
    });

    test('tracks syncedCount across multiple auto-sync and manual-sync cycles without double counting', () async {
      final simulator = DeviceSimulator();
      addTearDown(simulator.dispose);

      final delivered = <SensorReading>[];
      final connection = ConnectionSimulator(
        deviceIds: simulator.deviceIds,
        onDeliverReading: delivered.add,
        autoDisconnectEnabled: false,
      );
      addTearDown(connection.dispose);

      final sub = simulator.readings.listen(connection.handleGeneratedReading);
      addTearDown(sub.cancel);

      // Online live delivery does NOT increment syncedCount
      simulator.emitSlotsForTesting(4);
      await Future<void>.delayed(Duration.zero);
      expect(connection.syncedCountOf('DEVICE_01'), 0);

      // Cycle 1: Auto-sync on reconnect (5 readings)
      connection.setDeviceOnline('DEVICE_01', false);
      simulator.emitSlotsForTesting(5);
      await Future<void>.delayed(Duration.zero);
      expect(connection.bufferedCountOf('DEVICE_01'), 5);
      expect(connection.syncedCountOf('DEVICE_01'), 0);

      connection.setDeviceOnline('DEVICE_01', true);
      expect(connection.bufferedCountOf('DEVICE_01'), 0);
      expect(connection.syncedCountOf('DEVICE_01'), 5);

      // Calling manual sync afterwards does not double-count
      expect(connection.syncDeviceBacklog('DEVICE_01'), 0);
      expect(connection.syncedCountOf('DEVICE_01'), 5);

      // Cycle 2: Manual sync (autoSyncOnReconnect = false, 7 readings)
      connection.autoSyncOnReconnect = false;
      connection.setDeviceOnline('DEVICE_01', false);
      simulator.emitSlotsForTesting(7);
      await Future<void>.delayed(Duration.zero);
      expect(connection.bufferedCountOf('DEVICE_01'), 7);

      connection.setDeviceOnline('DEVICE_01', true);
      expect(connection.bufferedCountOf('DEVICE_01'), 7);
      expect(connection.syncedCountOf('DEVICE_01'), 5);

      expect(connection.syncDeviceBacklog('DEVICE_01'), 7);
      expect(connection.bufferedCountOf('DEVICE_01'), 0);
      expect(connection.syncedCountOf('DEVICE_01'), 12);
      expect(connection.syncedCountOf('DEVICE_02'), 0);
    });

    test('tracks permanentlyLostCount independently and preserves counters across stop/start until reset', () async {
      final simulator = DeviceSimulator();
      addTearDown(simulator.dispose);

      final connection = ConnectionSimulator(
        deviceIds: simulator.deviceIds,
        onDeliverReading: (_) {},
        autoDisconnectEnabled: false,
      );
      addTearDown(connection.dispose);

      final sub = simulator.readings.listen(connection.handleGeneratedReading);
      addTearDown(sub.cancel);

      connection.injectDropNext('DEVICE_03', count: 10);
      simulator.emitSlotsForTesting(12);
      await Future<void>.delayed(Duration.zero);

      expect(connection.permanentlyLostCountOf('DEVICE_03'), 10);
      expect(connection.bufferedCountOf('DEVICE_03'), 0);
      expect(connection.syncedCountOf('DEVICE_03'), 0);
      expect(connection.permanentlyLostCountOf('DEVICE_04'), 0);

      // Stop and start does not reset counters
      connection.stop();
      connection.start();
      expect(connection.permanentlyLostCountOf('DEVICE_03'), 10);

      // Explicit reset clears all counters
      connection.reset();
      expect(connection.permanentlyLostCountOf('DEVICE_03'), 0);
      expect(connection.syncedCountOf('DEVICE_03'), 0);
      expect(connection.bufferedCountOf('DEVICE_03'), 0);
    });

    test('integrates with DataProcessor so injectDropNext creates permanent unhealable gaps', () async {
      final anchor = DateTime.utc(2026, 12, 19, 12, 0, 0);
      final simulator = DeviceSimulator(nowProvider: () => anchor);
      addTearDown(simulator.dispose);

      final processor = DataProcessor(
        deviceIds: simulator.deviceIds,
        nowProvider: () => anchor,
      );
      final connection = ConnectionSimulator(
        deviceIds: simulator.deviceIds,
        onDeliverReading: processor.ingest,
        onPermanentLoss: processor.markPermanentlyLost,
        autoDisconnectEnabled: false,
      );
      addTearDown(connection.dispose);

      final sub = simulator.readings.listen(connection.handleGeneratedReading);
      addTearDown(sub.cancel);

      // Emit seq 1..3 normally
      simulator.emitSlotsForTesting(3, startTime: anchor);
      await Future<void>.delayed(Duration.zero);

      // Permanently discard next 10 readings (seq 4..13) on DEVICE_01
      connection.injectDropNext('DEVICE_01', count: 10);
      simulator.emitSlotsForTesting(10, startTime: anchor);
      await Future<void>.delayed(Duration.zero);

      // Emit seq 14..15 normally
      simulator.emitSlotsForTesting(2, startTime: anchor);
      await Future<void>.delayed(Duration.zero);

      // Attempt to deliver a late reading for discarded seq 8 directly
      final lateForLost = SensorReading(
        deviceId: 'DEVICE_01',
        sequenceNumber: 8,
        deviceTimestamp: anchor.add(const Duration(milliseconds: 8 * 20)),
        sensorValue: 77.0,
      );
      expect(processor.ingest(lateForLost), IngestResult.duplicate);

      final d1 = processor.buildDeviceSnapshot(
        'DEVICE_01',
        status: connection.statusOf('DEVICE_01'),
        bufferedCount: connection.bufferedCountOf('DEVICE_01'),
        syncedCount: connection.syncedCountOf('DEVICE_01'),
        permanentlyLostCount: connection.permanentlyLostCountOf('DEVICE_01'),
      );
      expect(d1.permanentlyLostCount, 10);
      expect(d1.unresolvedMissingCount, 10);
      expect(d1.unresolvedMissingSequences, {4, 5, 6, 7, 8, 9, 10, 11, 12, 13});
      expect(d1.readings.map((r) => r.sequenceNumber).toList(), [
        1,
        2,
        3,
        14,
        15,
      ]);
      expect(d1.latestReading!.sequenceNumber, 15);
    });

    test(
      'random dropouts last between 2 and 5 seconds independently per device',
      () {
        final scheduler = _FakeTimerScheduler(
          DateTime.utc(2026, 12, 20, 12, 0, 0),
        );
        final offlineStart = <String, DateTime>{};
        final measuredDurations = <String, List<Duration>>{
          'DEVICE_01': [],
          'DEVICE_02': [],
          'DEVICE_03': [],
        };
        var sawIndependentOffline = false;

        late final ConnectionSimulator connection;
        connection = ConnectionSimulator(
          deviceIds: const ['DEVICE_01', 'DEVICE_02', 'DEVICE_03'],
          onDeliverReading: (_) {},
          onStateChanged: (deviceId) {
            final status = connection.statusOf(deviceId);
            if (status == DeviceStatus.offline) {
              offlineStart[deviceId] = scheduler.now;
              // Check that at least one other device remains online
              final othersOnline = const ['DEVICE_01', 'DEVICE_02', 'DEVICE_03']
                  .where((id) => id != deviceId)
                  .any((id) => connection.statusOf(id) == DeviceStatus.online);
              if (othersOnline) {
                sawIndependentOffline = true;
              }
            } else {
              final startedAt = offlineStart.remove(deviceId);
              if (startedAt != null) {
                measuredDurations[deviceId]!.add(
                  scheduler.now.difference(startedAt),
                );
              }
            }
          },
          random: math.Random(7),
          nowProvider: () => scheduler.now,
          timerFactory: scheduler.createTimer,
        );
        addTearDown(connection.dispose);

        // Verify default 2-5 second configuration
        expect(connection.minDisconnectDuration, const Duration(seconds: 2));
        expect(connection.maxDisconnectDuration, const Duration(seconds: 5));

        connection.start();

        // Advance virtual clock until every device completes at least 2 cycles
        var steps = 0;
        while (measuredDurations.values.any((list) => list.length < 2) &&
            steps < 100) {
          expect(scheduler.fireNext(), isTrue);
          steps += 1;
        }

        expect(sawIndependentOffline, isTrue);
        for (final entry in measuredDurations.entries) {
          expect(entry.value.length, greaterThanOrEqualTo(2));
          for (final duration in entry.value) {
            expect(duration, greaterThanOrEqualTo(const Duration(seconds: 2)));
            expect(duration, lessThanOrEqualTo(const Duration(seconds: 5)));
          }
        }
      },
    );

    test(
      'random dropouts last between 2 and 5 seconds independently per device',
      () {
        final scheduler = _FakeTimerScheduler(
          DateTime.utc(2026, 12, 20, 12, 0, 0),
        );
        final offlineStart = <String, DateTime>{};
        final measuredDurations = <String, List<Duration>>{
          'DEVICE_01': [],
          'DEVICE_02': [],
          'DEVICE_03': [],
        };
        var sawIndependentOffline = false;

        late final ConnectionSimulator connection;
        connection = ConnectionSimulator(
          deviceIds: const ['DEVICE_01', 'DEVICE_02', 'DEVICE_03'],
          onDeliverReading: (_) {},
          onStateChanged: (deviceId) {
            final status = connection.statusOf(deviceId);
            if (status == DeviceStatus.offline) {
              offlineStart[deviceId] = scheduler.now;
              // Check that at least one other device remains online
              final othersOnline = const ['DEVICE_01', 'DEVICE_02', 'DEVICE_03']
                  .where((id) => id != deviceId)
                  .any((id) => connection.statusOf(id) == DeviceStatus.online);
              if (othersOnline) {
                sawIndependentOffline = true;
              }
            } else {
              final startedAt = offlineStart.remove(deviceId);
              if (startedAt != null) {
                measuredDurations[deviceId]!.add(
                  scheduler.now.difference(startedAt),
                );
              }
            }
          },
          random: math.Random(7),
          nowProvider: () => scheduler.now,
          timerFactory: scheduler.createTimer,
        );
        addTearDown(connection.dispose);

        // Verify default 2-5 second configuration
        expect(connection.minDisconnectDuration, const Duration(seconds: 2));
        expect(connection.maxDisconnectDuration, const Duration(seconds: 5));

        connection.start();

        // Advance virtual clock until every device completes at least 2 cycles
        var steps = 0;
        while (measuredDurations.values.any((list) => list.length < 2) &&
            steps < 100) {
          expect(scheduler.fireNext(), isTrue);
          steps += 1;
        }

        expect(sawIndependentOffline, isTrue);
        for (final entry in measuredDurations.entries) {
          expect(entry.value.length, greaterThanOrEqualTo(2));
          for (final duration in entry.value) {
            expect(duration, greaterThanOrEqualTo(const Duration(seconds: 2)));
            expect(duration, lessThanOrEqualTo(const Duration(seconds: 5)));
          }
        }
      },
    );
  });
}

class _FakeTimer implements Timer {
  _FakeTimer(this.fireAt, this.callback);

  final DateTime fireAt;
  final void Function() callback;
  bool _isActive = true;

  @override
  bool get isActive => _isActive;

  @override
  int get tick => _isActive ? 0 : 1;

  @override
  void cancel() {
    _isActive = false;
  }
}

class _FakeTimerScheduler {
  _FakeTimerScheduler(this.now);

  DateTime now;
  final List<_FakeTimer> _timers = [];

  Timer createTimer(Duration duration, void Function() callback) {
    final timer = _FakeTimer(now.add(duration), callback);
    _timers.add(timer);
    return timer;
  }

  bool fireNext() {
    _timers.removeWhere((t) => !t.isActive);
    if (_timers.isEmpty) return false;

    _timers.sort((a, b) => a.fireAt.compareTo(b.fireAt));
    final next = _timers.removeAt(0);
    if (next.fireAt.isAfter(now)) {
      now = next.fireAt;
    }
    next.cancel();
    next.callback();
    return true;
  }
}
