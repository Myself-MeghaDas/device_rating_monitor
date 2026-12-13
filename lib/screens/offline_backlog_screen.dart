import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/device_model.dart';
import '../providers/monitoring_provider.dart';

/// Second page showing offline-stored readings and outage/sync history,
/// with a manual "Sync Offline Data" action.
class OfflineBacklogScreen extends StatelessWidget {
  const OfflineBacklogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: const Text(
          'Offline Storage & Sync',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 17,
          ),
        ),
      ),
      body: Consumer<MonitoringProvider>(
        builder: (context, provider, _) {
          final summary = provider.summary;
          final isNetOnline = provider.isHostNetworkOnline;
          final devicesWithBacklog = provider.deviceIds
              .map((id) => provider.snapshotFor(id))
              .where((s) => s.bufferedCount > 0)
              .toList();
          final history = provider.outageHistory;

          return ListView(
            padding: const EdgeInsets.all(14),
            children: [
              // Sync control card
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isNetOnline
                                  ? 'Network: ONLINE'
                                  : 'Network: OFFLINE (Buffering)',
                              style: TextStyle(
                                color: isNetOnline
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFFF59E0B),
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Stored Offline Readings: ${summary.totalBuffered}',
                              style: const TextStyle(
                                color: Color(0xFFCBD5E1),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                        FilledButton.icon(
                          onPressed: summary.totalBuffered > 0
                              ? () {
                                  final synced = provider.syncOfflineBacklogs();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        synced > 0
                                            ? 'Synced $synced offline readings to dashboard.'
                                            : 'Devices are still offline. Reconnect network to sync.',
                                      ),
                                    ),
                                  );
                                }
                              : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF38BDF8),
                            foregroundColor: const Color(0xFF0F172A),
                          ),
                          icon: const Icon(Icons.sync_rounded, size: 18),
                          label: const Text('Sync Offline Data'),
                        ),
                      ],
                    ),
                    const Divider(color: Color(0xFF334155), height: 22),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Auto-Sync on Reconnect',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'Turn OFF to hold offline data here until you tap Sync Offline Data.',
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 11.5,
                        ),
                      ),
                      value: provider.autoSyncOnReconnect,
                      activeThumbColor: const Color(0xFF38BDF8),
                      onChanged: provider.setAutoSyncOnReconnect,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'PENDING OFFLINE BACKLOGS',
                style: TextStyle(
                  color: Color(0xFF94A3B8),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: 8),
              if (devicesWithBacklog.isEmpty)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'No readings currently waiting in offline storage.',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                  ),
                )
              else
                ...devicesWithBacklog.map((snapshot) {
                  final readings =
                      provider.bufferedReadingsFor(snapshot.deviceId);
                  final first = readings.isNotEmpty ? readings.first : null;
                  final last = readings.isNotEmpty ? readings.last : null;

                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF282118),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.6),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.storage_rounded,
                          color: Color(0xFFF59E0B),
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${snapshot.deviceId} • ${snapshot.bufferedCount} readings stored',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              if (first != null && last != null)
                                Text(
                                  'Seq #${first.sequenceNumber}–#${last.sequenceNumber} • ${_fmt(first.deviceTimestamp)} to ${_fmt(last.deviceTimestamp)}',
                                  style: const TextStyle(
                                    color: Color(0xFFCBD5E1),
                                    fontSize: 11.5,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              const SizedBox(height: 16),
              const Text(
                'OUTAGE & SYNC HISTORY',
                style: TextStyle(
                  color: Color(0xFF94A3B8),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: 8),
              if (history.isEmpty)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'No disconnections recorded yet.',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                  ),
                )
              else
                ...history.map((OfflineOutageRecord record) {
                  final color = record.isSynced
                      ? const Color(0xFF10B981)
                      : const Color(0xFFF59E0B);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${record.deviceId} (${record.reason})',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Off: ${_fmt(record.disconnectedAt)} • '
                                'On: ${record.reconnectedAt != null ? _fmt(record.reconnectedAt!) : 'Still Offline'} • '
                                'Buffered: ${record.bufferedCount}',
                                style: const TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            record.isSynced ? 'SYNCED' : 'PENDING',
                            style: TextStyle(
                              color: color,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          );
        },
      ),
    );
  }

  String _fmt(DateTime dt) {
    final l = dt.toLocal();
    return '${l.hour.toString().padLeft(2, '0')}:'
        '${l.minute.toString().padLeft(2, '0')}:'
        '${l.second.toString().padLeft(2, '0')}';
  }
}

