import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../design/tokens.dart' show HermesSpace;
import '../models/connection.dart';
import '../services/webapp_link_migration.dart';

class WebappLinkBanner extends StatefulWidget {
  const WebappLinkBanner({super.key, required this.connection, required this.migration, this.settings = false, this.onSwitched});
  final SavedConnection connection;
  final WebappLinkMigration migration;
  final bool settings;
  final VoidCallback? onSwitched;

  @override
  State<WebappLinkBanner> createState() => _WebappLinkBannerState();
}

class _WebappLinkBannerState extends State<WebappLinkBanner> {
  bool offered = false;
  bool busy = false;
  late Uri url;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(WebappLinkBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.connection.id != widget.connection.id || oldWidget.connection.dashboardUrl != widget.connection.dashboardUrl || oldWidget.settings != widget.settings || oldWidget.migration != widget.migration) {
      _load();
    }
  }

  void _load() {
    final current = ++generation;
    url = widget.connection.dashboardUri ?? Uri.parse(widget.connection.effectiveDashboardUrl);
    offered = false;
    if (widget.settings) {
      offered = webappCandidateFor(url) != null;
      return;
    }
    widget.migration.offerFor(widget.connection.id, url).then((candidate) {
      if (mounted && generation == current) setState(() => offered = candidate != null);
    }, onError: (Object _) {});
  }

  Future<void> _accept() async {
    if (busy) return;
    setState(() => busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final s = Strings.of(context);
    final migration = widget.migration;
    WebappLinkResult result;
    try {
      if (widget.settings) await migration.reoffer(widget.connection.id);
      result = await migration.acceptWithResult(widget.connection.id, url);
    } catch (_) {
      result = WebappLinkResult.unknown;
    }
    final ok = result == WebappLinkResult.switched;
    final message = switch (result) {
      WebappLinkResult.wrongCredentials => s.webappLinkWrongCredentials,
      WebappLinkResult.privateLaunch => s.webappLinkPrivateLaunch,
      WebappLinkResult.network => s.webappLinkNetworkFailure,
      WebappLinkResult.unknown => s.webappLinkFailure,
      WebappLinkResult.switched => migration.restartRequired
          ? '${s.webappLinkSuccess}. ${s.webappLinkRestartHint}'
          : s.webappLinkSuccess,
    };
    if (messenger.mounted) messenger.showSnackBar(SnackBar(content: Text(message)));
    if (!mounted) return;
    setState(() { busy = false; if (ok) offered = false; });
    if (ok) widget.onSwitched?.call();
  }

  Future<void> _dismiss() async {
    await widget.migration.dismiss(widget.connection.id);
    if (mounted) setState(() => offered = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!offered) return const SizedBox.shrink();
    final s = Strings.of(context);
    if (widget.settings) {
      return ListTile(title: Text(s.webappLinkSettings), onTap: busy ? null : _accept, trailing: busy ? Semantics(label: s.webappLinkConnecting, child: Text(s.webappLinkConnecting)) : null);
    }
    return Card(child: Padding(padding: const EdgeInsets.all(HermesSpace.x4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(s.webappLinkOffer),
      if (busy) Semantics(label: s.webappLinkConnecting, child: Text(s.webappLinkConnecting)) else Wrap(children: [
        TextButton(onPressed: _accept, child: Text(s.webappLinkAccept)),
        TextButton(onPressed: _dismiss, child: Text(s.webappLinkDismiss)),
      ]),
    ])));
  }
}
