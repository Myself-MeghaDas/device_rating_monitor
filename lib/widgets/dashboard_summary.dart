import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/device_model.dart';
import '../providers/monitoring_provider.dart';

/// Top KPI summary bar and global simulation controls.
class DashboardSummary extends StatelessWidget {
  const DashboardSummary({super.key});

  @override
  Widget build(BuildContext context) {
    return Selector<MonitoringProvider, DashboardSummarySnapshot>(
      selector: (_, provider) => provider.summary,
      builder: (context, summary, _) {
        final provider = context.read<MonitoringProvider>();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF334155)),
          ),
          child: Wrap(
            spacing: 16,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 18,
                runSpacing: 8,
                children: [
                  _KpiTile(label: 'TOTAL DEVICES', value: '${summary.totalDevices}'),
                  _KpiTile(
                    label: 'ONLINE',
                    value: '${summary.onlineCount}',
                    color: const Color(0xFF10B981),
                  ),
                  _KpiTile(
                    label: 'OFFLINE',
                    value: '${summary.offlineCount}',
                    color: summary.offlineCount > 0
                        ? const Color(0xFFF59E0B)
                        : Colors.white70,
                  ),
                  _KpiTile(
                    label: 'PROCESSED',
                    value: '${summary.totalProcessed}',
                    color: const Color(0xFF38BDF8),
                  ),
                  _KpiTile(
                    label: 'BUFFERED',
                    value: '${summary.totalBuffered}',
                    color: summary.totalBuffered > 0
                        ? const Color(0xFFF59E0B)
                        : Colors.white70,
                  ),
                  _KpiTile(
                    label: 'MISSING (UNRESOLVED)',
                    value: '${summary.totalUnresolvedMissing}',
                    color: summary.totalUnresolvedMissing > 0
                        ? const Color(0xFFF43F5E)
                        : Colors.white70,
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: summary.isRunning ? provider.stop : provider.start,
                    style: FilledButton.styleFrom(
                      backgroundColor: summary.isRunning
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF10B981),
                      foregroundColor: const Color(0xFF0F172A),
                    ),
                    icon: Icon(
                      summary.isRunning ? Icons.pause : Icons.play_arrow,
                      size: 18,
                    ),
                    label: Text(summary.isRunning ? 'Pause' : 'Start'),
                  ),
                  OutlinedButton.icon(
                    onPressed: provider.reset,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF475569)),
                    ),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Reset'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    this.color = Colors.white,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF94A3B8),
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 18,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

