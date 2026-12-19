import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import '../models/device_model.dart';
import '../models/sensor_reading.dart';

/// Per-device network state, backlog queue, and fault-injection counters.
class _DeviceNetworkState {
  _DeviceNetworkState(this.deviceId);

  final String deviceId;
  DeviceStatus status = DeviceStatus.online;
  final ListQueue<SensorReading> backlog = ListQueue<SensorReading>();

  bool manualOverride = false;
  int dropRemaining = 0;
  int delayRemaining = 0;
  Duration delayDuration = const Duration(seconds: 2);
  int syncedCount = 0;
  int permanentlyLostCount = 0;

  Timer? disconnectTimer;
  Timer? reconnectTimer;
  int? activeOutageId;
}

/// Callback invoked when a reading is delivered over the network to the
/// dashboard's data processor.
typedef ReadingDeliveryCallback = void Function(SensorReading reading);

/// Callback invoked when a device's connectivity state or backlog count changes.
typedef ConnectionStateChangedCallback = void Function(String deviceId);

/// Callback invoked when a reading is permanently discarded (lost).
typedef PermanentLossCallback = void Function(
  String deviceId,
  int sequenceNumber,
);

/// Factory function for creating one-shot timers (injectable for testing).
typedef TimerFactory = Timer Function(
  Duration duration,
  void Function() callback,
);

/// Simulates independent per-device network connectivity, offline buffering,
/// automatic backlog recovery, and manual fault injection.
///
/// Sits strictly between [DeviceSimulator] (sensor generation) and
/// [DataProcessor] (dashboard ingestion).
class ConnectionSimulator {
  ConnectionSimulator({
    required List<String> deviceIds,
    required this.onDeliverReading,
    this.onStateChanged,
    this.onPermanentLoss,
    this.minDisconnectDuration = const Duration(seconds: 2),
    this.maxDisconnectDuration = const Duration(seconds: 5),
    this.minOnlineInterval = const Duration(seconds: 6),
    this.maxOnlineInterval = const Duration(seconds: 16),
    this.autoDisconnectEnabled = true,
    this.autoSyncOnReconnect = true,
    math.Random? random,
    DateTime Function()? nowProvider,
    TimerFactory? timerFactory,
  }) : _random = random ?? math.Random(),
       _nowProvider = nowProvider ?? DateTime.now,
       _timerFactory = timerFactory ?? Timer.new {
    for (final id in deviceIds) {
      _states[id] = _DeviceNetworkState(id);
    }
  }

  final ReadingDeliveryCallback onDeliverReading;
  final ConnectionStateChangedCallback? onStateChanged;
  final PermanentLossCallback? onPermanentLoss;
  final Duration minDisconnectDuration;
  final Duration maxDisconnectDuration;
  final Duration minOnlineInterval;
  final Duration maxOnlineInterval;
  final math.Random _random;
  final DateTime Function() _nowProvider;
  final TimerFactory _timerFactory;

  bool autoDisconnectEnabled;
  bool autoSyncOnReconnect;
  bool _isRunning = false;
  bool _isDisposed = false;

  final Map<String, _DeviceNetworkState> _states = {};
  final Set<Timer> _delayedDeliveryTimers = {};
  final List<OfflineOutageRecord> _outageHistory = [];
  int _nextOutageId = 1;

  bool get isRunning => _isRunning;

  /// Returns recent offline outage and sync records (newest first).
  List<OfflineOutageRecord> get outageHistory =>
      List<OfflineOutageRecord>.unmodifiable(_outageHistory.reversed);

  /// Returns an unmodifiable copy of buffered readings for [deviceId].
  List<SensorReading> bufferedReadingsOf(String deviceId) {
    final backlog = _states[deviceId]?.backlog;
    if (backlog == null || backlog.isEmpty) return const [];
    return List<SensorReading>.unmodifiable(backlog);
  }

  /// Returns the current [DeviceStatus] for [deviceId].
  DeviceStatus statusOf(String deviceId) {
    return _states[deviceId]?.status ?? DeviceStatus.online;
  }

  /// Returns the number of readings currently buffered in [deviceId]'s backlog.
  int bufferedCountOf(String deviceId) {
    return _states[deviceId]?.backlog.length ?? 0;
  }

  /// Returns the cumulative number of buffered readings synced for [deviceId].
  int syncedCountOf(String deviceId) {
    return _states[deviceId]?.syncedCount ?? 0;
  }

  /// Returns the cumulative number of readings permanently lost for [deviceId].
  int permanentlyLostCountOf(String deviceId) {
    return _states[deviceId]?.permanentlyLostCount ?? 0;
  }

  /// Total buffered readings across all devices.
  int get totalBufferedCount {
    var total = 0;
    for (final state in _states.values) {
      total += state.backlog.length;
    }
    return total;
  }

  /// Starts independent random disconnection timers for all devices.
  void start() {
    if (_isDisposed || _isRunning) return;
    _isRunning = true;
    if (autoDisconnectEnabled) {
      for (final state in _states.values) {
        if (state.manualOverride) continue;
        if (state.status == DeviceStatus.online) {
          _scheduleNextDisconnect(state);
        } else {
          _scheduleReconnect(state);
        }
      }
    }
  }

  /// Stops random disconnection/reconnection timers without clearing queues.
  void stop() {
    if (!_isRunning) return;
    _isRunning = false;
    for (final state in _states.values) {
      state.disconnectTimer?.cancel();
      state.disconnectTimer = null;
      state.reconnectTimer?.cancel();
      state.reconnectTimer = null;
    }
  }

  /// Resets all devices to ONLINE, cancels timers, and clears all backlogs.
  void reset() {
    stop();
    for (final timer in _delayedDeliveryTimers) {
      timer.cancel();
    }
    _delayedDeliveryTimers.clear();

    _outageHistory.clear();

    for (final state in _states.values) {
      state.status = DeviceStatus.online;
      state.backlog.clear();
      state.manualOverride = false;
      state.dropRemaining = 0;
      state.delayRemaining = 0;
      state.syncedCount = 0;
      state.permanentlyLostCount = 0;
      state.activeOutageId = null;
      onStateChanged?.call(state.deviceId);
    }
  }

  /// Routes a newly generated [reading] from [DeviceSimulator].
  ///
  /// - If fault-injected to drop: discards the reading (simulates packet loss).
  /// - If fault-injected to delay: schedules delivery after a delay.
  /// - If device is OFFLINE: enqueues in the device's in-memory backlog.
  /// - If device is ONLINE: delivers immediately to the data processor.
  void handleGeneratedReading(SensorReading reading) {
    if (_isDisposed) return;
    final state = _states[reading.deviceId];
    if (state == null) return;

    if (state.dropRemaining > 0) {
      state.dropRemaining -= 1;
      state.permanentlyLostCount += 1;
      onPermanentLoss?.call(reading.deviceId, reading.sequenceNumber);
      onStateChanged?.call(reading.deviceId);
      return;
    }

    if (state.delayRemaining > 0) {
      state.delayRemaining -= 1;
      final delay = state.delayDuration;
      late final Timer timer;
      timer = _timerFactory(delay, () {
        _delayedDeliveryTimers.remove(timer);
        if (_isDisposed) return;
        if (state.status == DeviceStatus.offline) {
          state.backlog.addLast(reading);
          _updateActiveOutageCount(state);
          onStateChanged?.call(state.deviceId);
        } else {
          onDeliverReading(reading);
        }
      });
      _delayedDeliveryTimers.add(timer);
      return;
    }

    if (state.status == DeviceStatus.offline) {
      state.backlog.addLast(reading);
      _updateActiveOutageCount(state);
      onStateChanged?.call(state.deviceId);
      return;
    }

    onDeliverReading(reading);
  }

  /// Manually sets a device ONLINE or OFFLINE.
  ///
  /// When [manualOverride] is true, random disconnections are paused for this
  /// device until [clearManualOverride] is called (or it is toggled back online
  /// with `manualOverride: false`).
  void setDeviceOnline(
    String deviceId,
    bool online, {
    bool manualOverride = true,
  }) {
    final state = _states[deviceId];
    if (state == null || _isDisposed) return;

    state.disconnectTimer?.cancel();
    state.disconnectTimer = null;
    state.reconnectTimer?.cancel();
    state.reconnectTimer = null;
    state.manualOverride = manualOverride;

    if (online) {
      _transitionToOnline(state);
      if (_isRunning && autoDisconnectEnabled && !state.manualOverride) {
        _scheduleNextDisconnect(state);
      }
    } else {
      _transitionToOffline(state);
    }
  }

  /// Sets all devices ONLINE or OFFLINE simultaneously (e.g. when the host
  /// device's Wi-Fi / mobile data connection drops or recovers).
  void setAllDevicesOnline(bool online, {bool manualOverride = false}) {
    for (final id in _states.keys) {
      setDeviceOnline(id, online, manualOverride: manualOverride);
    }
  }

  /// Toggles a device between ONLINE and OFFLINE for manual testing.
  void toggleDeviceConnection(String deviceId) {
    final state = _states[deviceId];
    if (state == null) return;
    final goingOnline = state.status == DeviceStatus.offline;
    setDeviceOnline(deviceId, goingOnline, manualOverride: !goingOnline);
  }

  /// Re-enables automatic random disconnections for [deviceId].
  void clearManualOverride(String deviceId) {
    final state = _states[deviceId];
    if (state == null) return;
    state.manualOverride = false;
    if (_isRunning &&
        autoDisconnectEnabled &&
        state.status == DeviceStatus.online) {
      _scheduleNextDisconnect(state);
    }
  }

  /// Drops the next [count] generated readings for [deviceId] to test missing
  /// sequence detection and graph gaps.
  void injectDropNext(String deviceId, {int count = 5}) {
    final state = _states[deviceId];
    if (state == null || count <= 0) return;
    state.dropRemaining += count;
  }

  /// Delays the next [count] generated readings for [deviceId] by [delay] to
  /// test out-of-order arrival and gap healing.
  void injectDelayNext(
    String deviceId, {
    int count = 5,
    Duration delay = const Duration(seconds: 2),
  }) {
    final state = _states[deviceId];
    if (state == null || count <= 0) return;
    state.delayRemaining += count;
    state.delayDuration = delay;
  }

  /// Flushes any pending offline backlog for [deviceId] if it is ONLINE.
  /// Returns the number of readings synced.
  int syncDeviceBacklog(String deviceId) {
    final state = _states[deviceId];
    if (state == null || state.status == DeviceStatus.offline) return 0;
    if (state.backlog.isEmpty) return 0;

    var count = 0;
    while (state.backlog.isNotEmpty) {
      final buffered = state.backlog.removeFirst();
      onDeliverReading(buffered);
      state.syncedCount += 1;
      count += 1;
    }

    _markOutageSynced(deviceId);
    onStateChanged?.call(deviceId);
    return count;
  }

  /// Flushes pending offline backlogs for all currently ONLINE devices.
  /// Returns total readings synced.
  int syncAllPending() {
    var total = 0;
    for (final id in _states.keys) {
      total += syncDeviceBacklog(id);
    }
    return total;
  }

  void _transitionToOffline(
    _DeviceNetworkState state, {
    String reason = 'Connection Cut',
  }) {
    if (state.status == DeviceStatus.offline) return;
    state.status = DeviceStatus.offline;

    final outageId = _nextOutageId++;
    state.activeOutageId = outageId;
    _outageHistory.add(
      OfflineOutageRecord(
        id: outageId,
        deviceId: state.deviceId,
        disconnectedAt: _nowProvider(),
        bufferedCount: state.backlog.length,
        isSynced: false,
        reason: reason,
      ),
    );
    if (_outageHistory.length > 100) {
      _outageHistory.removeAt(0);
    }

    onStateChanged?.call(state.deviceId);
  }

  void _transitionToOnline(_DeviceNetworkState state) {
    final wasOffline = state.status == DeviceStatus.offline;
    state.status = DeviceStatus.online;

    final now = _nowProvider();
    _markOutageReconnected(state, now);

    if (autoSyncOnReconnect && state.backlog.isNotEmpty) {
      while (state.backlog.isNotEmpty) {
        final buffered = state.backlog.removeFirst();
        onDeliverReading(buffered);
        state.syncedCount += 1;
      }
      _markOutageSynced(state.deviceId);
    }

    if (wasOffline || state.backlog.isEmpty) {
      onStateChanged?.call(state.deviceId);
    }
  }

  void _updateActiveOutageCount(_DeviceNetworkState state) {
    final id = state.activeOutageId;
    if (id == null) return;
    final idx = _outageHistory.lastIndexWhere((r) => r.id == id);
    if (idx == -1) return;
    final prev = _outageHistory[idx];
    _outageHistory[idx] = OfflineOutageRecord(
      id: prev.id,
      deviceId: prev.deviceId,
      disconnectedAt: prev.disconnectedAt,
      reconnectedAt: prev.reconnectedAt,
      bufferedCount: state.backlog.length,
      isSynced: prev.isSynced,
      reason: prev.reason,
    );
  }

  void _markOutageReconnected(_DeviceNetworkState state, DateTime now) {
    final id = state.activeOutageId;
    if (id == null) return;
    final idx = _outageHistory.lastIndexWhere((r) => r.id == id);
    if (idx == -1) return;
    final prev = _outageHistory[idx];
    _outageHistory[idx] = OfflineOutageRecord(
      id: prev.id,
      deviceId: prev.deviceId,
      disconnectedAt: prev.disconnectedAt,
      reconnectedAt: now,
      bufferedCount: state.backlog.length,
      isSynced: state.backlog.isEmpty,
      reason: prev.reason,
    );
    state.activeOutageId = null;
  }

  void _markOutageSynced(String deviceId) {
    for (var i = 0; i < _outageHistory.length; i++) {
      final item = _outageHistory[i];
      if (item.deviceId == deviceId && !item.isSynced) {
        _outageHistory[i] = OfflineOutageRecord(
          id: item.id,
          deviceId: item.deviceId,
          disconnectedAt: item.disconnectedAt,
          reconnectedAt: item.reconnectedAt ?? _nowProvider(),
          bufferedCount: item.bufferedCount,
          isSynced: true,
          reason: item.reason,
        );
      }
    }
  }

  void _scheduleNextDisconnect(_DeviceNetworkState state) {
    if (!_isRunning ||
        _isDisposed ||
        !autoDisconnectEnabled ||
        state.manualOverride) {
      return;
    }

    state.disconnectTimer?.cancel();
    final onlineDelay = _randomDurationBetween(
      minOnlineInterval,
      maxOnlineInterval,
    );

    state.disconnectTimer = _timerFactory(onlineDelay, () {
      if (!_isRunning || _isDisposed || state.manualOverride) return;
      _transitionToOffline(state);
      _scheduleReconnect(state);
    });
  }

  void _scheduleReconnect(_DeviceNetworkState state) {
    if (!_isRunning || _isDisposed || state.manualOverride) return;

    state.reconnectTimer?.cancel();
    final offlineDuration = _randomDurationBetween(
      minDisconnectDuration,
      maxDisconnectDuration,
    );

    state.reconnectTimer = _timerFactory(offlineDuration, () {
      if (_isDisposed || state.manualOverride) return;
      _transitionToOnline(state);
      if (_isRunning && autoDisconnectEnabled) {
        _scheduleNextDisconnect(state);
      }
    });
  }

  Duration _randomDurationBetween(Duration min, Duration max) {
    final minMs = min.inMilliseconds;
    final maxMs = max.inMilliseconds;
    if (maxMs <= minMs) return min;
    return Duration(milliseconds: minMs + _random.nextInt(maxMs - minMs + 1));
  }

  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;
    stop();
    for (final timer in _delayedDeliveryTimers) {
      timer.cancel();
    }
    _delayedDeliveryTimers.clear();
  }
}
