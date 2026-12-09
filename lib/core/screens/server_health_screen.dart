import 'dart:async';
import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import '../models/server_health.dart';
import '../services/server_health_service.dart';
import '../services/connection_status.dart';

class ServerHealthScreen extends StatefulWidget {
  const ServerHealthScreen({super.key, required this.service, this.connectionId});
  final ServerHealthService service;
  final String? connectionId;
  @override
  State<ServerHealthScreen> createState() => _ServerHealthScreenState();
}

class _ServerHealthScreenState extends State<ServerHealthScreen>
    with WidgetsBindingObserver {
  ServerHealth? health;
  Timer? _timer;
  int _generation = 0;
  int _manualInFlight = 0;
  bool _resumed = true;
  bool _bridgeChecked = false;
  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _resumed = binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    binding.addObserver(this);
    ConnectionStatusRegistry.instance.changes.addListener(_relayChanged);
    _refresh(bridge: false);
    if (_resumed) _startTimer();
  }

  bool get _visible => ModalRoute.of(context)?.isCurrent ?? true;

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_resumed && _visible) _refresh(bridge: false);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_resumed == resumed) return;
    _resumed = resumed;
    if (!resumed) {
      _timer?.cancel();
      _timer = null;
    } else {
      _startTimer();
      if (_visible) _refresh(bridge: false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    ConnectionStatusRegistry.instance.changes.removeListener(_relayChanged);
    super.dispose();
  }
  void _relayChanged() {
    if (mounted) setState(() {});
  }
  Future<void> _refresh({bool bridge = true}) async {
    if (!bridge && _manualInFlight > 0) return;
    final generation = ++_generation;
    if (bridge) _manualInFlight++;
    try {
      final result = await widget.service.refresh(includeBridge: bridge);
      if (mounted && generation == _generation) {
        setState(() {
          health = result;
          if (bridge) _bridgeChecked = true;
        });
      }
    } finally {
      if (bridge) _manualInFlight--;
    }
  }
  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final value = health;
    final id = widget.connectionId;
    final relay = id == null ? null : ConnectionStatusRegistry.instance.currentRaw(id)?.kind;
    final relayLabel = switch (relay) {
      ConnectionStatusKind.connected => s.healthRelayConnected,
      ConnectionStatusKind.gatewayUnavailable => s.healthRelayUnavailable,
      ConnectionStatusKind.gatewayLost => s.healthRelayLost,
      ConnectionStatusKind.reconnecting => s.healthReconnecting,
      _ => s.healthUnknown,
    };
    String count(int? n) => n?.toString() ?? s.healthUnknown;
    String state(String? value) => switch (value) {
      'running' => s.healthRunning,
      'stopped' => s.healthStopped,
      'connected' => s.healthConnected,
      'disconnected' => s.healthDisconnected,
      'starting' => s.healthStarting,
      'error' => s.healthError,
      _ => s.healthUnknown,
    };
    String reachable(bool? v) => v == null ? s.healthUnknown : v ? s.healthReachable : s.healthUnavailable;
    return Scaffold(
      appBar: AppBar(title: Text(s.healthTitle), actions: [
        IconButton(tooltip: s.healthRefresh, onPressed: () => _refresh(), icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(children: [
        ListTile(title: Text(s.healthDashboard)),
        ListTile(title: Text(reachable(value?.dashboardReachable))),
        ListTile(title: Text(s.healthGateway)),
        ListTile(title: Text(value?.gatewayState != null
            ? state(value!.gatewayState)
            : value?.gatewayRunning == true
                ? s.healthRunning
                : value?.gatewayRunning == false
                    ? s.healthStopped
                    : s.healthUnknown)),
        for (final name in const ['telegram', 'discord'])
          ListTile(title: Text('$name: ${state(value?.platforms[name])}')),
        ListTile(title: Text(s.healthConnection)),
        ListTile(title: Text(relayLabel)),
        ListTile(title: Text(s.healthBridge)),
        if (!_bridgeChecked)
          ListTile(title: Text(s.healthBridgePrompt))
        else ...[
          ListTile(title: Text(reachable(value?.bridgeReachable))),
          ListTile(title: Text(value?.allProfiles == true ? s.healthAllProfiles : s.healthCurrentProfile)),
          ListTile(title: Text('${s.healthPending}: ${count(value?.pending)}')),
          ListTile(title: Text('${s.healthFailed}: ${count(value?.failed)}')),
          ListTile(title: Text('${s.healthLeased}: ${count(value?.leased)}')),
          for (final entry in value?.profiles.entries ?? <MapEntry<String, ServerHealthQueue>>[])
            ListTile(title: Text(entry.key), subtitle: Text('${s.healthPending}: ${count(entry.value.pending)} · ${s.healthFailed}: ${count(entry.value.failed)} · ${s.healthLeased}: ${count(entry.value.leased)}')),
          ListTile(title: Text('${s.healthEngram}: ${reachable(value?.engramReachable)}')),
          for (final failure in value?.failures ?? <ServerHealthFailure>[])
            ListTile(title: Text('${failure.errorClass == 'Unknown' ? s.healthUnknown : failure.errorClass}: ${failure.message}'),
              subtitle: Text(failure.time?.toIso8601String() ?? s.healthUnknown)),
        ],
      ]),
    );
  }
}
