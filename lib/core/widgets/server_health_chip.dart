import 'package:flutter/material.dart';
import '../services/connection_status.dart';
import '../../l10n/app_localizations.dart';

class ServerHealthChip extends StatelessWidget {
  const ServerHealthChip({super.key, required this.onPressed, required this.dashboardReachable, this.relay});
  final VoidCallback onPressed;
  final bool dashboardReachable;
  final ConnectionStatusKind? relay;
  @override
  Widget build(BuildContext context) {
    final color = !dashboardReachable ? Colors.red : relay == ConnectionStatusKind.connected ? Colors.green : Colors.amber;
    return IconButton(
      tooltip: Strings.of(context).healthTitle,
      icon: Icon(Icons.monitor_heart_outlined, color: color),
      onPressed: onPressed,
    );
  }
}
