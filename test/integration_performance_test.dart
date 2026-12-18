import 'dart:async';

import 'package:device_rating_monitor/main.dart';
import 'package:device_rating_monitor/models/device_model.dart';
import 'package:device_rating_monitor/providers/monitoring_provider.dart';
import 'package:device_rating_monitor/screens/monitoring_dashboard.dart';
import 'package:device_rating_monitor/services/connection_simulator.dart';
import 'package:device_rating_monitor/services/data_processor.dart';
import 'package:device_rating_monitor/services/device_simulator.dart';
import 'package:device_rating_monitor/widgets/sensor_line_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  group('End-to-End Pipeline & Performance Benchmarks', () {
    test('processes 7,500 readings (10s @ 750/s) with 5s offline backlog recovery and bounded memory', () async {
      final simulator = DeviceSimulator();
      addTearDown(simulator.dispose);

      final processor = DataProcessor(deviceIds: simulator.deviceIds);
      final connection = ConnectionSimulator(
        deviceIds: simulator.deviceIds,
        onDeliverReading: processor.ingest,
        autoDisconnectEnabled: false,
      );
      addTearDown(connection.dispose);

      final sub = simulator.readings.listen(connection.handleGeneratedReading);
      addTearDown(sub.cancel);

      final stopwatch = Stopwatch()..start();

      // 2.5 seconds online (125 slots * 15 devices = 1,875 readings)
      simulator.emitSlotsForTesting(125);
      await Future<void>.delayed(Duration.zero);

      // Take DEVICE_04 offline for 5 seconds (250 slots)
      connection.setDeviceOnline('DEVICE_04', false);
      simulator.emitSlotsForTesting(250);
      await Future<void>.delayed(Duration.zero);

      expect(connection.bufferedCountOf('DEVICE_04'), 250);

      // Reconnect DEVICE_04 -> flushes 250 buffered readings
      connection.setDeviceOnline('DEVICE_04', true);
      expect(connection.bufferedCountOf('DEVICE_04'), 0);

      // 2.5 more seconds online (125 slots) -> total 500 slots = 10s @ 50Hz
      simulator.emitSlotsForTesting(125);
      await Future<void>.delayed(Duration.zero);

      stopwatch.stop();

      // Total processed: 500 slots * 15 devices = 7,500 readings, zero loss
      expect(processor.totalProcessed, 7500);
      expect(processor.totalUnresolvedMissing, 0);

      final d4Snapshot = processor.buildDeviceSnapshot(
        'DEVICE_04',
        status: DeviceStatus.online,
        bufferedCount: 0,
      );
      expect(d4Snapshot.processedCount, 500);
      expect(d4Snapshot.latestReading!.sequenceNumber, 500);
      // 10s window @ 50 Hz = 500 readings (seq 1..500)
      expect(d4Snapshot.readings.length, 500);

      // Emit another 20 seconds (1,000 slots = 15,000 readings) to verify
      // bounded memory stays <= 501 readings per device.
      simulator.emitSlotsForTesting(1000);
      await Future<void>.delayed(Duration.zero);

      final boundedSnapshot = processor.buildDeviceSnapshot(
        'DEVICE_04',
        status: DeviceStatus.online,
        bufferedCount: 0,
      );
      expect(processor.totalProcessed, 22500);
      expect(boundedSnapshot.readings.length, lessThanOrEqualTo(501));
      expect(boundedSnapshot.readings.first.sequenceNumber, greaterThan(990));

      // Report actual measured timing in test output
      final elapsedMs = stopwatch.elapsedMilliseconds;
      // ignore: avoid_print
      print(
        'BENCHMARK: 7,500 readings + 250-item backlog flush processed in '
        '${elapsedMs}ms',
      );
      expect(elapsedMs, lessThan(2000));
    });

    test('MonitoringProvider batches UI notifications and handles gap injection', () async {
      final simulator = DeviceSimulator();
      final provider = MonitoringProvider(
        deviceSimulator: simulator,
        uiRefreshInterval: const Duration(milliseconds: 40),
      )..setAutoDisconnectEnabled(false);
      addTearDown(provider.dispose);

      var notifyCount = 0;
      provider.addListener(() => notifyCount += 1);

      provider.start();
      // Emit 10 slots (150 readings across 15 devices) and allow 25 Hz batching
      // to flush once or twice.
      simulator.emitSlotsForTesting(10);
      await Future<void>.delayed(const Duration(milliseconds: 90));

      // Notifications are batched (~1-4) rather than firing 150 times.
      expect(notifyCount, greaterThan(0));
      expect(notifyCount, lessThan(10));
      expect(provider.summary.totalProcessed, greaterThanOrEqualTo(150));

      // Test manual gap injection while running so the 25 Hz batch timer flushes
      provider.injectDropNext('DEVICE_02', count: 3);
      simulator.emitSlotsForTesting(5);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      provider.stop();

      expect(provider.snapshotFor('DEVICE_02').unresolvedMissingCount, 3);

      // Reset clears everything cleanly
      provider.reset();
      expect(provider.summary.totalProcessed, 0);
      expect(provider.summary.totalUnresolvedMissing, 0);
    });
  });

  group('Host Network Connectivity Integration', () {
    test('tablet Wi-Fi status is independent from individual field device states', () async {
      final connectivityStream = StreamController<bool>.broadcast();
      addTearDown(connectivityStream.close);

      final simulator = DeviceSimulator();
      final provider = MonitoringProvider(
        deviceSimulator: simulator,
        onlineStatusStream: connectivityStream.stream,
        uiRefreshInterval: const Duration(milliseconds: 20),
        monitorPlatformConnectivity: false,
      );
      addTearDown(provider.dispose);
      provider.start();

      // Tablet Wi-Fi goes OFF -> tablet indicator updates, field devices stay ONLINE
      connectivityStream.add(false);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(provider.isHostNetworkOnline, isFalse);
      expect(provider.summary.onlineCount, 15);
      expect(provider.summary.offlineCount, 0);

      // Manually turn DEVICE_01 offline while tablet Wi-Fi is OFF
      provider.toggleDeviceConnection('DEVICE_01');
      simulator.emitSlotsForTesting(5);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(provider.snapshotFor('DEVICE_01').isOffline, isTrue);
      expect(provider.snapshotFor('DEVICE_01').bufferedCount, greaterThanOrEqualTo(5));

      // Tablet Wi-Fi comes back ON -> DEVICE_01 remains OFFLINE until manually reconnected
      connectivityStream.add(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(provider.isHostNetworkOnline, isTrue);
      expect(provider.snapshotFor('DEVICE_01').isOffline, isTrue);

      // Manually turn DEVICE_01 back ON -> autoSyncOnReconnect flushes backlog
      provider.toggleDeviceConnection('DEVICE_01');
      provider.stop();
      expect(provider.snapshotFor('DEVICE_01').isOnline, isTrue);
      expect(provider.snapshotFor('DEVICE_01').bufferedCount, 0);
    });

    testWidgets('DeviceCard renders clean header Switch without old action buttons', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => MonitoringProvider(monitorPlatformConnectivity: false),
          child: const MaterialApp(
            home: DeviceMonitorApp(autoStart: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Go Offline'), findsNothing);
      expect(find.text('Go Online'), findsNothing);
      expect(find.text('Drop'), findsNothing);
      expect(find.text('Delay'), findsNothing);
      expect(find.text('Lose 10 Readings'), findsWidgets);
      expect(find.byTooltip('Offline Storage & Sync'), findsOneWidget);

      // Toggle DEVICE_01 offline via its header Switch, then back online
      expect(find.text('OFFLINE'), findsOneWidget); // KPI label only
      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      expect(find.text('OFFLINE'), findsNWidgets(2)); // KPI label + DEVICE_01

      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      expect(find.text('OFFLINE'), findsOneWidget);
    });

    test('OfflineBacklogScreen manual sync flushes held backlog when autoSyncOnReconnect is false', () async {
      final simulator = DeviceSimulator();
      final provider = MonitoringProvider(
        deviceSimulator: simulator,
        uiRefreshInterval: const Duration(milliseconds: 20),
        monitorPlatformConnectivity: false,
      );
      addTearDown(provider.dispose);
      provider.setAutoSyncOnReconnect(false);
      provider.start();

      // Manually turn DEVICE_01 offline, buffer 3 slots (3 readings)
      provider.toggleDeviceConnection('DEVICE_01');
      simulator.emitSlotsForTesting(3);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(provider.summary.totalBuffered, greaterThanOrEqualTo(3));
      expect(provider.outageHistory.length, 1);

      // Turn DEVICE_01 back online, but autoSyncOnReconnect is false -> held for inspection
      provider.toggleDeviceConnection('DEVICE_01');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(provider.summary.totalBuffered, greaterThanOrEqualTo(3));

      // User taps "Sync Offline Data" on OfflineBacklogScreen
      final synced = provider.syncOfflineBacklogs();
      provider.stop();
      expect(synced, greaterThanOrEqualTo(3));
      expect(provider.summary.totalBuffered, 0);
      expect(provider.outageHistory.every((r) => r.isSynced), isTrue);
    });

    testWidgets('shows SnackBar toast when Wi-Fi goes offline and back online', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final connectivityStream = StreamController<bool>.broadcast();
      addTearDown(connectivityStream.close);

      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => MonitoringProvider(
            onlineStatusStream: connectivityStream.stream,
            monitorPlatformConnectivity: false,
          ),
          child: const MaterialApp(
            home: MonitoringDashboard(),
          ),
        ),
      );
      await tester.pump();

      connectivityStream.add(false);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.text('Wi-Fi / Network disconnected — device is offline'),
        findsOneWidget,
      );

      connectivityStream.add(true);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.text('Wi-Fi / Network restored — device is back online'),
        findsOneWidget,
      );
    });

    test('Lose 10 Readings permanently discards next 10 readings for selected device only and leaves permanent chart gap', () async {
      final simulator = DeviceSimulator();
      final provider = MonitoringProvider(
        deviceSimulator: simulator,
        uiRefreshInterval: const Duration(milliseconds: 20),
        monitorPlatformConnectivity: false,
      )..setAutoDisconnectEnabled(false);
      addTearDown(provider.dispose);

      provider.start();

      // Emit seq 1..3 for all devices
      simulator.emitSlotsForTesting(3);
      await Future<void>.delayed(const Duration(milliseconds: 35));

      // Trigger Lose 10 Readings on DEVICE_01
      provider.injectDropNext('DEVICE_01', count: 10);

      // Even if DEVICE_01 goes offline during those 10 readings, they must be
      // discarded (not buffered in offline backlog).
      provider.toggleDeviceConnection('DEVICE_01');
      simulator.emitSlotsForTesting(10); // seq 4..13
      await Future<void>.delayed(const Duration(milliseconds: 35));

      expect(provider.snapshotFor('DEVICE_01').bufferedCount, 0);

      // Reconnect DEVICE_01 and emit seq 14..16 (which buffer/deliver normally)
      provider.toggleDeviceConnection('DEVICE_01');
      simulator.emitSlotsForTesting(3); // seq 14..16
      await Future<void>.delayed(const Duration(milliseconds: 35));
      provider.stop();

      final d1 = provider.snapshotFor('DEVICE_01');
      final d2 = provider.snapshotFor('DEVICE_02');

      // DEVICE_01 permanently lost seq 4..13 (10 readings); DEVICE_02 kept all 16
      expect(d1.processedCount, 6);
      expect(d1.unresolvedMissingCount, 10);
      expect(d1.permanentlyLostCount, 10);
      expect(d1.syncedCount, 0);
      expect(d1.readings.map((r) => r.sequenceNumber).toList(), [1, 2, 3, 14, 15, 16]);
      expect(buildContiguousSegments(d1.readings).length, 2);

      expect(d2.processedCount, 16);
      expect(d2.unresolvedMissingCount, 0);
      expect(d2.permanentlyLostCount, 0);
      expect(buildContiguousSegments(d2.readings).length, 1);
    });

    testWidgets('DeviceCard displays BUF, SYNCED, LOST, and GAP counters and updates on reset', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final simulator = DeviceSimulator();
      final provider = MonitoringProvider(
        deviceSimulator: simulator,
        uiRefreshInterval: const Duration(milliseconds: 20),
        monitorPlatformConnectivity: false,
      )..setAutoDisconnectEnabled(false);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: const MaterialApp(
            home: MonitoringDashboard(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('BUF'), findsWidgets);
      expect(find.text('SYNCED'), findsWidgets);
      expect(find.text('LOST'), findsWidgets);
      expect(find.text('GAP'), findsWidgets);

      // Buffer 4 readings on DEVICE_01, reconnect to sync, and lose 10 on DEVICE_02
      provider.start();
      provider.toggleDeviceConnection('DEVICE_01');
      provider.injectDropNext('DEVICE_02', count: 10);
      simulator.emitSlotsForTesting(4);
      await tester.pump(const Duration(milliseconds: 40));

      expect(provider.snapshotFor('DEVICE_01').bufferedCount, 4);
      expect(provider.snapshotFor('DEVICE_02').permanentlyLostCount, 4);

      provider.toggleDeviceConnection('DEVICE_01');
      await tester.pump(const Duration(milliseconds: 40));
      expect(provider.snapshotFor('DEVICE_01').bufferedCount, 0);
      expect(provider.snapshotFor('DEVICE_01').syncedCount, 4);

      // Reset clears all counters
      provider.reset();
      await tester.pump();
      expect(provider.snapshotFor('DEVICE_01').syncedCount, 0);
      expect(provider.snapshotFor('DEVICE_02').permanentlyLostCount, 0);

      provider.dispose();
    });
  });
}

