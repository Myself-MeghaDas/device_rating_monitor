import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/device_model.dart';
import '../models/sensor_reading.dart';
import '../services/connection_simulator.dart';
import '../services/data_processor.dart';
import '../services/device_simulator.dart';

/// Bridges the pure-Dart simulation and data processing services to the
/// Flutter widget tree with batched 25 Hz UI notifications and real OS
/// network connectivity tracking.
class MonitoringProvider extends ChangeNotifier {
  MonitoringProvider({
    DeviceSimulator? deviceSimulator,
    DataProcessor? dataProcessor,
    ConnectionSimulator? connectionSimulator,
    this.uiRefreshInterval = const Duration(milliseconds: 40), // 25 Hz
    Stream<bool>? onlineStatusStream,
    Future<bool> Function()? checkInitialOnline,
    bool monitorPlatformConnectivity = true,
  }) : _deviceSimulator = deviceSimulator ?? DeviceSimulator() {
    final ids = _deviceSimulator.deviceIds;
    _dataProcessor = dataProcessor ?? DataProcessor(deviceIds: ids);
    _connectionSimulator = connectionSimulator ??
        ConnectionSimulator(
          deviceIds: ids,
          onDeliverReading: _handleDeliveredReading,
          onStateChanged: _markDeviceDirty,
          onPermanentLoss: _dataProcessor.markPermanentlyLost,
        );

    for (final id in ids) {
      _snapshots[id] = DeviceSnapshot.initial(id);
    }
    _summary = DashboardSummarySnapshot.empty(totalDevices: ids.length);

    _readingSubscription = _deviceSimulator.readings.listen(
      _connectionSimulator.handleGeneratedReading,
    );

    if (onlineStatusStream != null) {
      _connectivitySubscription = onlineStatusStream.listen(
        _applyHostConnectivity,
      );
    } else if (monitorPlatformConnectivity) {
      _initPlatformConnectivity(checkInitialOnline);
    }
  }

  final Duration uiRefreshInterval;
  final DeviceSimulator _deviceSimulator;
  late final DataProcessor _dataProcessor;
  late final ConnectionSimulator _connectionSimulator;
  late final StreamSubscription<SensorReading> _readingSubscription;
  StreamSubscription<bool>? _connectivitySubscription;

  final Map<String, DeviceSnapshot> _snapshots = {};
  final Set<String> _dirtyDevices = {};
  bool _summaryDirty = false;
  bool _isHostNetworkOnline = true;
  late DashboardSummarySnapshot _summary;

  Timer? _uiBatchTimer;
  bool _isDisposed = false;

  List<String> get deviceIds => _deviceSimulator.deviceIds;
  bool get isRunning => _deviceSimulator.isRunning;
  bool get isHostNetworkOnline => _isHostNetworkOnline;
  bool get autoDisconnectEnabled => _connectionSimulator.autoDisconnectEnabled;
  bool get autoSyncOnReconnect => _connectionSimulator.autoSyncOnReconnect;
  List<OfflineOutageRecord> get outageHistory =>
      _connectionSimulator.outageHistory;
  DashboardSummarySnapshot get summary => _summary;

  /// Returns the buffered readings currently queued for [deviceId].
  List<SensorReading> bufferedReadingsFor(String deviceId) {
    return _connectionSimulator.bufferedReadingsOf(deviceId);
  }

  /// Toggles whether backlogs flush automatically on reconnect or wait for
  /// manual sync on the Offline Backlog page.
  void setAutoSyncOnReconnect(bool enabled) {
    _connectionSimulator.autoSyncOnReconnect = enabled;
    _summaryDirty = true;
    _flushUiBatch();
  }

  /// Manually syncs all pending offline backlogs for online devices.
  int syncOfflineBacklogs() {
    final synced = _connectionSimulator.syncAllPending();
    for (final id in deviceIds) {
      _dirtyDevices.add(id);
    }
    _summaryDirty = true;
    _flushUiBatch();
    return synced;
  }

  /// Returns the latest immutable [DeviceSnapshot] for [deviceId].
  DeviceSnapshot snapshotFor(String deviceId) {
    return _snapshots[deviceId] ?? DeviceSnapshot.initial(deviceId);
  }

  Future<void> _initPlatformConnectivity(
    Future<bool> Function()? checkInitialOnline,
  ) async {
    try {
      final connectivity = Connectivity();
      final initialOnline = checkInitialOnline != null
          ? await checkInitialOnline()
          : _hasConnection(await connectivity.checkConnectivity());

      if (_isDisposed) return;
      _applyHostConnectivity(initialOnline);

      _connectivitySubscription = connectivity.onConnectivityChanged
          .map(_hasConnection)
          .listen(_applyHostConnectivity);
    } on MissingPluginException {
      // Headless unit/widget test environments without platform channels stay
      // online unless an explicit onlineStatusStream is injected.
    } on PlatformException {
      // Ignore platform channel errors if connectivity service is unavailable.
    }
  }

  static bool _hasConnection(List<ConnectivityResult> results) {
    return results.any((r) => r != ConnectivityResult.none);
  }

  void _applyHostConnectivity(bool online) {
    if (_isDisposed) return;
    _isHostNetworkOnline = online;
    _summaryDirty = true;
    _flushUiBatch();
  }

  /// Starts 50 Hz simulation and 25 Hz UI batching.
  void start() {
    if (_isDisposed || isRunning) return;
    _deviceSimulator.start();
    _connectionSimulator.start();
    _uiBatchTimer ??= Timer.periodic(
      uiRefreshInterval,
      (_) => _flushUiBatch(),
    );
    _summaryDirty = true;
    _flushUiBatch();
  }

  /// Pauses simulation and UI batch timer.
  void stop() {
    if (!isRunning) return;
    _deviceSimulator.stop();
    _connectionSimulator.stop();
    _uiBatchTimer?.cancel();
    _uiBatchTimer = null;
    _summaryDirty = true;
    _flushUiBatch();
  }

  /// Resets all devices, queues, processed history, and counters.
  void reset() {
    _uiBatchTimer?.cancel();
    _uiBatchTimer = null;
    _deviceSimulator.reset();
    _connectionSimulator.reset();
    _dataProcessor.reset();

    for (final id in deviceIds) {
      _dirtyDevices.add(id);
    }
    _summaryDirty = true;
    _flushUiBatch();
  }

  /// Enables or disables automatic random disconnections.
  void setAutoDisconnectEnabled(bool enabled) {
    _connectionSimulator.autoDisconnectEnabled = enabled;
    if (isRunning && enabled && _isHostNetworkOnline) {
      for (final id in deviceIds) {
        _connectionSimulator.clearManualOverride(id);
      }
    }
    _summaryDirty = true;
    _flushUiBatch();
  }

  /// Toggles a single device between ONLINE and OFFLINE.
  void toggleDeviceConnection(String deviceId) {
    _connectionSimulator.toggleDeviceConnection(deviceId);
    _markDeviceDirty(deviceId);
    _flushUiBatch();
  }

  /// Drops the next [count] readings for [deviceId] to test missing
  /// sequence detection and graph gaps.
  void injectDropNext(String deviceId, {int count = 10}) {
    _connectionSimulator.injectDropNext(deviceId, count: count);
  }

  /// Delays the next [count] readings for [deviceId] to test
  /// out-of-order arrival and gap healing.
  void injectDelayNext(
    String deviceId, {
    int count = 10,
    Duration delay = const Duration(seconds: 2),
  }) {
    _connectionSimulator.injectDelayNext(deviceId, count: count, delay: delay);
  }

  void _handleDeliveredReading(SensorReading reading) {
    _dataProcessor.ingest(reading);
    _markDeviceDirty(reading.deviceId);
  }

  void _markDeviceDirty(String deviceId) {
    _dirtyDevices.add(deviceId);
    _summaryDirty = true;
  }

  void _flushUiBatch() {
    if (_isDisposed || (_dirtyDevices.isEmpty && !_summaryDirty)) return;

    for (final id in _dirtyDevices) {
      _snapshots[id] = _dataProcessor.buildDeviceSnapshot(
        id,
        status: _connectionSimulator.statusOf(id),
        bufferedCount: _connectionSimulator.bufferedCountOf(id),
        syncedCount: _connectionSimulator.syncedCountOf(id),
        permanentlyLostCount: _connectionSimulator.permanentlyLostCountOf(id),
      );
    }
    _dirtyDevices.clear();

    var onlineCount = 0;
    var offlineCount = 0;
    for (final snapshot in _snapshots.values) {
      if (snapshot.isOnline) {
        onlineCount += 1;
      } else {
        offlineCount += 1;
      }
    }

    _summary = _dataProcessor.buildSummarySnapshot(
      onlineCount: onlineCount,
      offlineCount: offlineCount,
      totalBuffered: _connectionSimulator.totalBufferedCount,
      isRunning: isRunning,
    );
    _summaryDirty = false;

    notifyListeners();
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _uiBatchTimer?.cancel();
    _uiBatchTimer = null;
    _connectivitySubscription?.cancel();
    _readingSubscription.cancel();
    _connectionSimulator.dispose();
    _deviceSimulator.dispose();
    super.dispose();
  }
}
