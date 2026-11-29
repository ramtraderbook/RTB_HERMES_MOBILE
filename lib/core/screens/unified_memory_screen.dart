import 'package:flutter/material.dart';
import '../design/modal.dart' show HermesDialogAction, HermesDialogActionStyle, showHermesDialog, showHermesFormDialog;
import '../services/memory_bridge_client.dart';
import '../../l10n/app_localizations.dart';

class UnifiedMemoryScreen extends StatefulWidget {
  final MemoryBridgeClient client;
  const UnifiedMemoryScreen({required this.client, super.key});
  @override
  State<UnifiedMemoryScreen> createState() => _UnifiedMemoryScreenState();
}

class _UnifiedMemoryScreenState extends State<UnifiedMemoryScreen> {
  final query = TextEditingController();
  final domain = TextEditingController();
  MemoryStatus? status;
  MemorySearchResult? results;
  String? error;
  MemoryDetail? detail;
  @override
  void initState() {
    super.initState();
    widget.client.status().then((value) {
      if (mounted) setState(() => status = value);
    }).catchError((Object e) {
      if (mounted) setState(() => error = '$e');
    });
  }
  @override
  void dispose() {
    query.dispose();
    domain.dispose();
    super.dispose();
  }
  Future<void> search() async {
    try {
      final value = await widget.client.search(query.text, domain.text);
      if (mounted) setState(() => results = value);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }
  Future<void> open(String id) async {
    try {
      final value = await widget.client.get(id);
      if (mounted) setState(() => detail = value);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }
  Future<void> action(String action, {bool destructive = false}) async {
    var note = '';
    if (!destructive) {
      final confirmed = await showHermesFormDialog<bool>(
        context: context,
        useRootNavigator: true,
        title: action == 'dispute' ? Strings.of(context).rtbMemoryDispute : Strings.of(context).rtbMemoryCorrect,
        body: (context, setState) => TextField(onChanged: (value) => note = value),
        actions: [
          HermesDialogAction(label: Strings.of(context).rtbMemoryCancel, value: false, style: HermesDialogActionStyle.cancel),
          HermesDialogAction(label: Strings.of(context).rtbMemoryConfirm, value: true),
        ],
      );
      if (confirmed != true || !mounted) return;
    }
    if (destructive) {
      final confirmed = await showHermesDialog<bool>(
        context: context,
        useRootNavigator: true,
        title: Strings.of(context).rtbMemoryConfirmAction,
        actions: [
          HermesDialogAction(label: Strings.of(context).rtbMemoryCancel, value: false, style: HermesDialogActionStyle.cancel),
          HermesDialogAction(label: Strings.of(context).rtbMemoryConfirm, value: true),
        ],
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      final result = await widget.client.request(detail!.observation!.id, action, confirm: destructive, note: note);
      if (mounted) setState(() => error = result.success ? null : (result.reason ?? Strings.of(context).rtbMemoryActionDenied));
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(Strings.of(context).rtbMemoryTitle)),
    body: ListView(children: [
      if (status != null) Text('${Strings.of(context).rtbMemoryPending}: ${status!.pending} / ${Strings.of(context).rtbMemoryFailed}: ${status!.failed} / ${Strings.of(context).rtbMemoryReview}: ${status!.review}'),
      if (status?.store == 'unavailable') Text(status?.message ?? Strings.of(context).rtbMemoryUnavailable),
      if (error != null) Text(error!),
      TextField(
        controller: query,
        decoration: InputDecoration(labelText: Strings.of(context).rosterSearch),
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => search(),
      ),
      TextField(
        controller: domain,
        decoration: InputDecoration(labelText: Strings.of(context).rtbMemoryDomain),
      ),
      TextButton(onPressed: search, child: Text(Strings.of(context).rosterSearch)),
      if (results?.message != null) Text(results!.message!),
      for (final item in results?.results ?? <MemoryObservation>[])
        ListTile(title: Text(item.title), subtitle: Text('${item.topicKey} · ${item.createdAt}'), onTap: () => open(item.id)),
      if (detail?.observation != null) Text(detail!.observation!.content),
      if (detail?.provenance?.profile != null) Text('${Strings.of(context).rtbMemoryProfile}: ${detail!.provenance!.profile}'),
      if (detail?.provenance?.domain != null) Text('${Strings.of(context).rtbMemoryDomain}: ${detail!.provenance!.domain}'),
      if (detail?.provenance?.session != null) Text('${Strings.of(context).rtbMemorySession}: ${detail!.provenance!.session}'),
      if (detail?.provenance?.conversation != null) Text('${Strings.of(context).rtbMemoryConversation}: ${detail!.provenance!.conversation}'),
      if (detail?.provenance?.claimedSource != null) Text('${Strings.of(context).rtbMemoryClaimedSource}: ${detail!.provenance!.claimedSource}'),
      if (detail?.observation != null) ...[
        TextButton(onPressed: () => action('dispute'), child: Text(Strings.of(context).rtbMemoryDispute)),
        TextButton(onPressed: () => action('correct'), child: Text(Strings.of(context).rtbMemoryCorrect)),
        TextButton(onPressed: () => action('archive', destructive: true), child: Text(Strings.of(context).rtbMemoryArchive)),
        TextButton(onPressed: () => action('request_deletion', destructive: true), child: Text(Strings.of(context).rtbMemoryRequestDeletion)),
      ],
    ]),
  );
}
