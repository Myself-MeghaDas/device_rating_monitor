import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/device_model.dart';
import '../providers/monitoring_provider.dart';
import 'device_status_badge.dart';
import 'sensor_line_chart.dart';

/// Individual device monitoring card.
///
/// Subscribes via [Selector] to only this device's [DeviceSnapshot], avoiding
/// unnecessary rebuilds when other devices update.
class DeviceCard extends StatelessWidget {
  const DeviceCard({
    super.key,
    required this.deviceId,
  });

  final String deviceId;

  @override
  Widget build(BuildContext context) {
    return Selector<MonitoringProvider, DeviceSnapshot>(
      selector: (_, provider) => provider.snapshotFor(deviceId),
      builder: (context, snapshot, _) {
        final isOnline = snapshot.isOnline;
        final borderColor = isOnline
            ? const Color(0xFF334155)
            : const Color(0xFFF59E0B).withValues(alpha: 0.85);
        final cardBg = isOnline
            ? const Color(0xFF1E293B)
            : const Color(0xFF282118);

        final latest = snapshot.latestReading;
        final latestValueText =
            latest != null ? latest.sensorValue.toStringAsFixed(1) : '--.-';
        final seqText = latest != null ? '#${latest.sequenceNumber}' : '#--';
        final tsText = latest != null
            ? _formatTime(latest.deviceTimestamp)
            : '--:--:--.---';

        return Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor, width: isOnline ? 1 : 1.5),
          ),
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header: Device ID + Status Badge + Manual Connection Switch
              Row(
                children: [
                  Expanded(
                    child: Text(
                      snapshot.deviceId,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                  DeviceStatusBadge(status: snapshot.status),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: isOnline
                        ? 'Turn device offline'
                        : 'Turn device online',
                    child: SizedBox(
                      height: 24,
                      width: 40,
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: Switch(
                          value: isOnline,
                          activeThumbColor: const Color(0xFF10B981),
                          activeTrackColor:
                              const Color(0xFF10B981).withValues(alpha: 0.35),
                          inactiveThumbColor: const Color(0xFFF59E0B),
                          inactiveTrackColor:
                              const Color(0xFFF59E0B).withValues(alpha: 0.28),
                          onChanged: (_) => context
                              .read<MonitoringProvider>()
                              .toggleDeviceConnection(deviceId),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Primary Metrics Row (Value, Sequence, Device Timestamp)
              Row(
                children: [
                  _MetricChip(
                    label: 'VALUE',
                    value: latestValueText,
                    valueColor: isOnline
                        ? const Color(0xFF38BDF8)
                        : const Color(0xFFFBBF24),
                  ),
                  const SizedBox(width: 12),
                  _MetricChip(label: 'SEQ', value: seqText),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _MetricChip(
                        label: 'DEVICE TS',
                        value: tsText,
                        valueColor: const Color(0xFF94A3B8),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              // Backlog & Loss Counters Row (Buffered, Synced, Lost, Gap)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _MetricChip(
                    label: 'BUF',
                    value: '${snapshot.bufferedCount}',
                    valueColor: snapshot.bufferedCount > 0
                        ? const Color(0xFFF59E0B)
                        : Colors.white70,
                  ),
                  _MetricChip(
                    label: 'SYNCED',
                    value: '${snapshot.syncedCount}',
                    valueColor: snapshot.syncedCount > 0
                        ? const Color(0xFF10B981)
                        : Colors.white70,
                  ),
                  _MetricChip(
                    label: 'LOST',
                    value: '${snapshot.permanentlyLostCount}',
                    valueColor: snapshot.permanentlyLostCount > 0
                        ? const Color(0xFFF43F5E)
                        : Colors.white70,
                  ),
                  _MetricChip(
                    label: 'GAP',
                    value: '${snapshot.unresolvedMissingCount}',
                    valueColor: snapshot.unresolvedMissingCount > 0
                        ? const Color(0xFFF43F5E)
                        : Colors.white70,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Real-time line chart
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF1E293B)),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: SensorLineChart(
                    readings: snapshot.readings,
                    windowStart: snapshot.windowStart,
                    windowEnd: snapshot.windowEnd,
                    isOnline: isOnline,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              InkWell(
                onTap: () => context
                    .read<MonitoringProvider>()
                    .injectDropNext(deviceId, count: 10),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF43F5E).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: const Color(0xFFF43F5E).withValues(alpha: 0.45),
                    ),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.link_off_rounded,
                        size: 13,
                        color: Color(0xFFF43F5E),
                      ),
                      SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Lose 10 Readings',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Color(0xFFF43F5E),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    final h = local.hour.toString().padLeft(2, '0');
    final m = local.minute.toString().padLeft(2, '0');
    final s = local.second.toString().padLeft(2, '0');
    final ms = local.millisecond.toString().padLeft(3, '0');
    return '$h:$m:$s.$ms';
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({
    required this.label,
    required this.value,
    this.valueColor = Colors.white,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF64748B),
            fontSize: 9,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            color: valueColor,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
