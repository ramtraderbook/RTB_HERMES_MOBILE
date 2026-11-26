import '../../../design/tokens.dart' show HermesSpace;

import 'package:flutter/material.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/logical_teams.dart';

/// Creates or edits a phone-only logical team. Pops the [LogicalTeam] to save;
/// the caller persists it through [LogicalTeams] (whose validation applies).
/// There is no member cap: any number of roster bots can be selected.
class TeamEditorPage extends StatefulWidget {
  const TeamEditorPage({super.key, this.initial, required this.rosterNames});

  final LogicalTeam? initial;
  final List<String> rosterNames;

  @override
  State<TeamEditorPage> createState() => _TeamEditorPageState();
}

class _TeamEditorPageState extends State<TeamEditorPage> {
  late final TextEditingController _name = TextEditingController(text: widget.initial?.name ?? '');
  late final TextEditingController _coordinator = TextEditingController(text: widget.initial?.coordinator ?? 'default');
  late final Set<String> _selected = {...?widget.initial?.members};
  String _query = '';
  bool _nameError = false;
  bool _coordinatorError = false;

  /// Roster names plus any saved member no longer in the roster, so editing
  /// never silently drops a member.
  List<String> get _candidates => [
        ...widget.rosterNames,
        for (final m in widget.initial?.members ?? const <String>[])
          if (!widget.rosterNames.contains(m)) m,
      ];

  @override
  void dispose() {
    _name.dispose();
    _coordinator.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final coordinator = _coordinator.text.trim();
    if (name.isEmpty || coordinator.isEmpty) {
      setState(() {
        _nameError = name.isEmpty;
        _coordinatorError = coordinator.isEmpty;
      });
      return;
    }
    Navigator.of(context).pop(LogicalTeam(
      id: widget.initial?.id ?? 'team-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      coordinator: coordinator,
      members: [for (final c in _candidates) if (_selected.contains(c)) c],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final q = _query.toLowerCase();
    final visible = [for (final c in _candidates) if (c.toLowerCase().contains(q)) c];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.initial == null ? s.rtbTeamsNew : s.rtbTeamsEdit),
        actions: [TextButton(key: const ValueKey('team-editor-save'), onPressed: _save, child: Text(s.botSave))],
      ),
      body: CustomScrollView(slivers: [
        SliverList.list(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(HermesSpace.x4, HermesSpace.x4, HermesSpace.x4, HermesSpace.x2),
            child: TextField(
              key: const ValueKey('team-editor-name'),
              controller: _name,
              decoration: InputDecoration(labelText: s.rtbTeamsName, errorText: _nameError ? s.rtbTeamsNameRequired : null),
            ),
          ),
          if (_nameError || _coordinatorError) SizedBox.shrink(key: const ValueKey('team-editor-error')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HermesSpace.x4, vertical: HermesSpace.x2),
            child: TextField(
              key: const ValueKey('team-editor-coordinator'),
              controller: _coordinator,
              decoration: InputDecoration(labelText: s.rtbTeamsCoordinatorLabel, errorText: _coordinatorError ? s.rtbTeamsCoordinatorRequired : null),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HermesSpace.x4, vertical: HermesSpace.x2),
            child: TextField(
              key: const ValueKey('team-editor-search'),
              decoration: InputDecoration(labelText: s.rtbTeamsSearch, prefixIcon: const Icon(Icons.search)),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          ListTile(
            title: Text(s.rtbTeamsSelected(_selected.length)),
            trailing: TextButton(
              key: const ValueKey('team-editor-select-all'),
              onPressed: () => setState(() => _selected.addAll(visible)),
              child: Text(s.rtbTeamsSelectAll),
            ),
          ),
        ]),
        SliverList.builder(
          itemCount: visible.length,
          itemBuilder: (context, i) {
            final name = visible[i];
            return CheckboxListTile(
              key: ValueKey('team-editor-member-$name'),
              value: _selected.contains(name),
              title: Text(name),
              onChanged: (on) => setState(() => on == true ? _selected.add(name) : _selected.remove(name)),
            );
          },
        ),
      ]),
    );
  }
}
