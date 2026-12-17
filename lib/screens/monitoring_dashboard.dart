import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/monitoring_provider.dart';
import '../widgets/dashboard_summary.dart';
import '../widgets/device_card.dart';
import 'offline_backlog_screen.dart';

/// Main tablet/desktop dashboard displaying summary KPIs and 15 live devices.
class MonitoringDashboard extends StatefulWidget {
  const MonitoringDashboard({super.key});

  @override
  State<MonitoringDashboard> createState() => _MonitoringDashboardState();
}

class _MonitoringDashboardState extends State<MonitoringDashboard> {
  MonitoringProvider? _provider;
  bool? _lastHostNetworkOnline;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = context.read<MonitoringProvider>();
    if (!identical(_provider, provider)) {
      _provider?.removeListener(_onProviderChanged);
      _provider = provider;
      _lastHostNetworkOnline = provider.isHostNetworkOnline;
      provider.addListener(_onProviderChanged);
    }
  }

  void _onProviderChanged() {
    final provider = _provider;
    if (!mounted || provider == null) return;

    final current = provider.isHostNetworkOnline;
    if (_lastHostNetworkOnline != null && _lastHostNetworkOnline != current) {
      _lastHostNetworkOnline = current;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showConnectivityToast(current);
      });
    } else {
      _lastHostNetworkOnline = current;
    }
  }

  void _showConnectivityToast(bool isOnline) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    final color =
        isOnline ? const Color(0xFF10B981) : const Color(0xFFF59E0B);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: color.withValues(alpha: 0.7)),
          ),
          duration: const Duration(seconds: 3),
          content: Row(
            children: [
              Icon(
                isOnline ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                color: color,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isOnline
                      ? 'Wi-Fi / Network restored — device is back online'
                      : 'Wi-Fi / Network disconnected — device is offline',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
  }

  @override
  void dispose() {
    _provider?.removeListener(_onProviderChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final deviceIds = context.read<MonitoringProvider>().deviceIds;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: const Row(
          children: [
            Icon(Icons.sensors, color: Color(0xFF38BDF8)),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'IoT Field Device Monitor',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                    ),
                  ),
                  Text(
                    '15 Devices • 50 Hz • 750 readings/s',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Selector<MonitoringProvider, int>(
            selector: (_, p) => p.summary.totalBuffered,
            builder: (context, buffered, _) {
              return IconButton(
                tooltip: 'Offline Storage & Sync',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const OfflineBacklogScreen(),
                    ),
                  );
                },
                icon: Badge(
                  isLabelVisible: buffered > 0,
                  label: Text('$buffered'),
                  child: const Icon(
                    Icons.storage_rounded,
                    size: 20,
                    color: Color(0xFF38BDF8),
                  ),
                ),
              );
            },
          ),
          Selector<MonitoringProvider, bool>(
            selector: (_, p) => p.isHostNetworkOnline,
            builder: (context, isNetOnline, _) {
              final color = isNetOnline
                  ? const Color(0xFF10B981)
                  : const Color(0xFFF59E0B);
              return Container(
                margin: const EdgeInsets.only(right: 12),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: color.withValues(alpha: 0.55)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isNetOnline ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                      size: 14,
                      color: color,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      isNetOnline ? 'NET ON' : 'NET OFF',
                      style: TextStyle(
                        color: color,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Column(
          children: [
            const DashboardSummary(),
            const SizedBox(height: 12),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final crossAxisCount = width >= 1100
                      ? 3
                      : width >= 680
                          ? 2
                          : 1;
                  final aspectRatio = crossAxisCount == 3
                      ? 1.30
                      : crossAxisCount == 2
                          ? 1.40
                          : 1.55;

                  return GridView.builder(
                    itemCount: deviceIds.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: aspectRatio,
                    ),
                    itemBuilder: (context, index) {
                      return DeviceCard(deviceId: deviceIds[index]);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
