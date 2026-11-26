import 'package:flutter/material.dart';
import '../services/memory_bridge_client.dart';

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
    if (destructive) {
      final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('Confirm action'),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm'))],
      ));
      if (confirmed != true || !mounted) return;
    }
    try {
      final result = await widget.client.request(detail!.observation!.id, action, confirm: destructive);
      if (mounted) setState(() => error = result.status == 'refused' ? result.reason : null);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Memoria unificada')),
    body: ListView(children: [
      if (status != null) Text('Pending: ${status!.pending} / Failed: ${status!.failed} / Review: ${status!.review}'),
      if (status?.store == 'unavailable') Text(status?.message ?? 'memoria compartida temporalmente no disponible'),
      if (error != null) Text(error!),
      TextField(controller: query, textInputAction: TextInputAction.search, onSubmitted: (_) => search()),
      TextField(controller: domain),
      if (results?.message != null) Text(results!.message!),
      for (final item in results?.results ?? <MemoryObservation>[])
        ListTile(title: Text(item.title), subtitle: Text('${item.topicKey} · ${item.createdAt}'), onTap: () => open(item.id)),
      if (detail?.observation != null) Text(detail!.observation!.content),
      if (detail?.provenance?.profile != null) Text('Profile: ${detail!.provenance!.profile}'),
      if (detail?.provenance?.domain != null) Text('Domain: ${detail!.provenance!.domain}'),
      if (detail?.provenance?.session != null) Text('Session: ${detail!.provenance!.session}'),
      if (detail?.provenance?.conversation != null) Text('Conversation: ${detail!.provenance!.conversation}'),
      if (detail?.provenance?.claimedSource != null) Text('Claimed source: ${detail!.provenance!.claimedSource}'),
      if (detail?.observation != null) ...[
        TextButton(onPressed: () => action('dispute'), child: const Text('Dispute')),
        TextButton(onPressed: () => action('correct'), child: const Text('Correct')),
        TextButton(onPressed: () => action('archive', destructive: true), child: const Text('Archive')),
        TextButton(onPressed: () => action('request_deletion', destructive: true), child: const Text('Request deletion')),
      ],
    ]),
  );
}
