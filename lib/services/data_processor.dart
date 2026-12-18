import '../models/device_model.dart';
import '../models/sensor_reading.dart';

/// Outcome of processing a single [SensorReading] in [DataProcessor].
enum IngestResult {
  accepted,
  healedGap,
  duplicate,
  staleExpired,
  unknownDevice,
}

class _DeviceDataState {
  _DeviceDataState(this.deviceId);

  final String deviceId;
  final List<SensorReading> readings = [];
  final Set<int> seenSequences = {};
  final Set<int> unresolvedMissingSequences = {};
  final Set<int> permanentlyLostSequences = {};

  int? highestSequenceSeen;
  SensorReading? latestReading;
  DateTime? latestDeviceTimestamp;

  int processedCount = 0;
  int duplicateCount = 0;
  int version = 0;
}

/// Pure Dart ingestion and time-series processing layer.
///
/// Responsibilities:
/// - Stamps dashboard arrival [receivedTimestamp] while preserving immutable
///   [deviceTimestamp].
/// - Rejects duplicate sequence numbers in O(1).
/// - Inserts out-of-order and backlog readings chronologically without
///   overwriting newer readings.
/// - Detects missing sequence numbers as unresolved gaps and heals them if
///   delayed readings arrive later.
/// - Enforces a bounded time-based history window per device.
class DataProcessor {
  DataProcessor({
    required List<String> deviceIds,
    this.historyWindow = const Duration(seconds: 10),
    this.maxReadingsPerDevice = 600,
    DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? DateTime.now {
    for (final id in deviceIds) {
      _devices[id] = _DeviceDataState(id);
    }
  }

  final Duration historyWindow;
  final int maxReadingsPerDevice;
  final DateTime Function() _nowProvider;

  final Map<String, _DeviceDataState> _devices = {};

  int _totalProcessed = 0;

  int get totalProcessed => _totalProcessed;

  int get totalUnresolvedMissing {
    var total = 0;
    for (final state in _devices.values) {
      total += state.unresolvedMissingSequences.length;
    }
    return total;
  }

  /// Processes an incoming [rawReading] delivered from the network layer.
  IngestResult ingest(SensorReading rawReading) {
    final state = _devices[rawReading.deviceId];
    if (state == null) return IngestResult.unknownDevice;

    final reading = rawReading.stampReceived(_nowProvider().toUtc());
    final seq = reading.sequenceNumber;

    // 1. Duplicate or permanently-lost sequence check.
    if (state.seenSequences.contains(seq) ||
        state.permanentlyLostSequences.contains(seq)) {
      state.duplicateCount += 1;
      state.version += 1;
      return IngestResult.duplicate;
    }

    // 2. Reject readings already outside the retained time window unless they
    //    heal a tracked unresolved gap.
    if (state.latestDeviceTimestamp != null &&
        !state.unresolvedMissingSequences.contains(seq)) {
      final cutoff = state.latestDeviceTimestamp!.subtract(historyWindow);
      if (reading.deviceTimestamp.isBefore(cutoff)) {
        return IngestResult.staleExpired;
      }
    }

    // 3. Gap detection and gap healing.
    var healed = false;
    final highest = state.highestSequenceSeen;
    if (highest == null) {
      state.highestSequenceSeen = seq;
    } else if (seq > highest) {
      for (var missing = highest + 1; missing < seq; missing++) {
        state.unresolvedMissingSequences.add(missing);
      }
      state.highestSequenceSeen = seq;
    } else {
      healed = state.unresolvedMissingSequences.remove(seq);
    }

    // 4. Chronological insertion by deviceTimestamp (fast-path O(1) append).
    _insertChronologically(state.readings, reading);
    state.seenSequences.add(seq);

    // 5. Never overwrite a newer latestReading with an older backlog reading.
    if (state.latestReading == null ||
        seq > state.latestReading!.sequenceNumber) {
      state.latestReading = reading;
    }

    if (state.latestDeviceTimestamp == null ||
        reading.deviceTimestamp.isAfter(state.latestDeviceTimestamp!)) {
      state.latestDeviceTimestamp = reading.deviceTimestamp;
    }

    // 6. Enforce bounded time-based history window.
    _evictExpired(state);

    state.processedCount += 1;
    state.version += 1;
    _totalProcessed += 1;

    return healed ? IngestResult.healedGap : IngestResult.accepted;
  }

  /// Builds an immutable [DeviceSnapshot] for [deviceId] combined with live
  /// connectivity and buffer counts from the network layer.
  DeviceSnapshot buildDeviceSnapshot(
    String deviceId, {
    required DeviceStatus status,
    required int bufferedCount,
    int syncedCount = 0,
    int permanentlyLostCount = 0,
  }) {
    final state = _devices[deviceId];
    if (state == null) return DeviceSnapshot.initial(deviceId);

    final windowEnd = state.latestDeviceTimestamp;
    final windowStart = windowEnd?.subtract(historyWindow);

    return DeviceSnapshot(
      deviceId: deviceId,
      status: status,
      latestReading: state.latestReading,
      bufferedCount: bufferedCount,
      syncedCount: syncedCount,
      permanentlyLostCount: permanentlyLostCount,
      processedCount: state.processedCount,
      unresolvedMissingCount: state.unresolvedMissingSequences.length,
      duplicateCount: state.duplicateCount,
      readings: List<SensorReading>.from(state.readings),
      unresolvedMissingSequences: Set<int>.from(
        state.unresolvedMissingSequences,
      ),
      windowStart: windowStart,
      windowEnd: windowEnd,
      version: state.version,
    );
  }

  /// Builds an immutable [DashboardSummarySnapshot].
  DashboardSummarySnapshot buildSummarySnapshot({
    required int onlineCount,
    required int offlineCount,
    required int totalBuffered,
    required bool isRunning,
  }) {
    return DashboardSummarySnapshot(
      totalDevices: _devices.length,
      onlineCount: onlineCount,
      offlineCount: offlineCount,
      totalProcessed: _totalProcessed,
      totalBuffered: totalBuffered,
      totalUnresolvedMissing: totalUnresolvedMissing,
      isRunning: isRunning,
    );
  }

  /// Marks [sequenceNumber] as permanently lost for [deviceId] so late or
  /// duplicate arrivals can never fill the gap.
  void markPermanentlyLost(String deviceId, int sequenceNumber) {
    final state = _devices[deviceId];
    if (state == null) return;
    state.permanentlyLostSequences.add(sequenceNumber);
    state.unresolvedMissingSequences.add(sequenceNumber);
    state.version += 1;
  }

  /// Clears all processed readings and counters across all devices.
  void reset() {
    _totalProcessed = 0;
    for (final state in _devices.values) {
      state.readings.clear();
      state.seenSequences.clear();
      state.unresolvedMissingSequences.clear();
      state.permanentlyLostSequences.clear();
      state.highestSequenceSeen = null;
      state.latestReading = null;
      state.latestDeviceTimestamp = null;
      state.processedCount = 0;
      state.duplicateCount = 0;
      state.version += 1;
    }
  }

  void _insertChronologically(
    List<SensorReading> list,
    SensorReading reading,
  ) {
    if (list.isEmpty || _compareChronological(list.last, reading) <= 0) {
      list.add(reading);
      return;
    }

    var low = 0;
    var high = list.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_compareChronological(list[mid], reading) <= 0) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    list.insert(low, reading);
  }

  int _compareChronological(SensorReading a, SensorReading b) {
    final tsCompare = a.deviceTimestamp.compareTo(b.deviceTimestamp);
    if (tsCompare != 0) return tsCompare;
    return a.sequenceNumber.compareTo(b.sequenceNumber);
  }

  void _evictExpired(_DeviceDataState state) {
    if (state.readings.isEmpty || state.latestDeviceTimestamp == null) return;

    final cutoff = state.latestDeviceTimestamp!.subtract(historyWindow);
    var evictedAny = false;

    while (state.readings.isNotEmpty &&
        (state.readings.first.deviceTimestamp.isBefore(cutoff) ||
            state.readings.length > maxReadingsPerDevice)) {
      final evicted = state.readings.removeAt(0);
      state.seenSequences.remove(evicted.sequenceNumber);
      evictedAny = true;
    }

    if (evictedAny && state.readings.isNotEmpty) {
      final oldestRetainedSeq = state.readings.first.sequenceNumber;
      state.unresolvedMissingSequences
          .removeWhere((seq) => seq < oldestRetainedSeq);
      state.permanentlyLostSequences
          .removeWhere((seq) => seq < oldestRetainedSeq);
    }
  }
}

