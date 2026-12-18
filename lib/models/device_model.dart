import 'dart:collection';
import 'package:flutter/foundation.dart';

import 'sensor_reading.dart';

/// Network connectivity state of a monitored device.
enum DeviceStatus {
  online,
  offline,
}

/// Immutable UI-facing snapshot of a single device's state at a point in time.
///
/// [version] is incremented whenever the device's state changes so `Selector`
/// widgets can perform O(1) equality checks without deep-comparing [readings].
@immutable
class DeviceSnapshot {
  DeviceSnapshot({
    required this.deviceId,
    required this.status,
    required this.latestReading,
    required this.bufferedCount,
    required this.syncedCount,
    required this.permanentlyLostCount,
    required this.processedCount,
    required this.unresolvedMissingCount,
    required this.duplicateCount,
    required List<SensorReading> readings,
    required Set<int> unresolvedMissingSequences,
    required this.windowStart,
    required this.windowEnd,
    required this.version,
  })  : readings = UnmodifiableListView<SensorReading>(readings),
        unresolvedMissingSequences =
            UnmodifiableSetView<int>(unresolvedMissingSequences);

  factory DeviceSnapshot.initial(String deviceId) {
    return DeviceSnapshot(
      deviceId: deviceId,
      status: DeviceStatus.online,
      latestReading: null,
      bufferedCount: 0,
      syncedCount: 0,
      permanentlyLostCount: 0,
      processedCount: 0,
      unresolvedMissingCount: 0,
      duplicateCount: 0,
      readings: const [],
      unresolvedMissingSequences: const {},
      windowStart: null,
      windowEnd: null,
      version: 0,
    );
  }

  final String deviceId;
  final DeviceStatus status;
  final SensorReading? latestReading;
  final int bufferedCount;
  final int syncedCount;
  final int permanentlyLostCount;
  final int processedCount;
  final int unresolvedMissingCount;
  final int duplicateCount;
  final UnmodifiableListView<SensorReading> readings;
  final UnmodifiableSetView<int> unresolvedMissingSequences;
  final DateTime? windowStart;
  final DateTime? windowEnd;
  final int version;

  bool get isOnline => status == DeviceStatus.online;
  bool get isOffline => status == DeviceStatus.offline;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DeviceSnapshot &&
        other.deviceId == deviceId &&
        other.version == version &&
        other.status == status &&
        other.bufferedCount == bufferedCount &&
        other.syncedCount == syncedCount &&
        other.permanentlyLostCount == permanentlyLostCount;
  }

  @override
  int get hashCode => Object.hash(
        deviceId,
        version,
        status,
        bufferedCount,
        syncedCount,
        permanentlyLostCount,
      );
}

/// Immutable aggregate KPI snapshot for the dashboard header.
@immutable
class DashboardSummarySnapshot {
  const DashboardSummarySnapshot({
    required this.totalDevices,
    required this.onlineCount,
    required this.offlineCount,
    required this.totalProcessed,
    required this.totalBuffered,
    required this.totalUnresolvedMissing,
    required this.isRunning,
  });

  const DashboardSummarySnapshot.empty({this.totalDevices = 15})
      : onlineCount = totalDevices,
        offlineCount = 0,
        totalProcessed = 0,
        totalBuffered = 0,
        totalUnresolvedMissing = 0,
        isRunning = false;

  final int totalDevices;
  final int onlineCount;
  final int offlineCount;
  final int totalProcessed;
  final int totalBuffered;
  final int totalUnresolvedMissing;
  final bool isRunning;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DashboardSummarySnapshot &&
        other.totalDevices == totalDevices &&
        other.onlineCount == onlineCount &&
        other.offlineCount == offlineCount &&
        other.totalProcessed == totalProcessed &&
        other.totalBuffered == totalBuffered &&
        other.totalUnresolvedMissing == totalUnresolvedMissing &&
        other.isRunning == isRunning;
  }

  @override
  int get hashCode => Object.hash(
        totalDevices,
        onlineCount,
        offlineCount,
        totalProcessed,
        totalBuffered,
        totalUnresolvedMissing,
        isRunning,
      );
}

/// Record of an offline disconnection event and its buffered/synced readings.
@immutable
class OfflineOutageRecord {
  const OfflineOutageRecord({
    required this.id,
    required this.deviceId,
    required this.disconnectedAt,
    this.reconnectedAt,
    required this.bufferedCount,
    required this.isSynced,
    required this.reason,
  });

  final int id;
  final String deviceId;
  final DateTime disconnectedAt;
  final DateTime? reconnectedAt;
  final int bufferedCount;
  final bool isSynced;
  final String reason;
}


