  import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'providers/monitoring_provider.dart';
import 'screens/monitoring_dashboard.dart';


void main() {
  runApp(const DeviceMonitorApp());
}

class DeviceMonitorApp extends StatelessWidget {
  const DeviceMonitorApp({
    super.key,
    this.autoStart = true,
  });

  final bool autoStart;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) {
        final provider = MonitoringProvider();
        if (autoStart) {
          provider.start();
        }
        return provider;
      },
      child: MaterialApp(
        title: 'IoT Device Monitor',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: const Color(0xFF0F172A),
        ),
        home: const MonitoringDashboard(),
      ),
    );
  }
}
