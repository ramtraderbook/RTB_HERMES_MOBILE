import 'package:flutter/material.dart';

import '../../../../l10n/app_localizations.dart';

import '../../../design/hermes_design.dart';
import '../../../models/kanban.dart';
import '../../../services/kanban_client.dart';
import '../../state/logical_teams.dart';
import 'team_editor.dart';

/// Loads the current authoritative Kanban board, without copying task state.
Future<List<KanbanTask>> loadTeamTasks(KanbanClient client) async {
  final board = await client.getCurrentBoard();
  return [for (final column in board.columns) ...column.tasks];
}

class TeamsScreen extends StatefulWidget {
  const TeamsScreen({super.key, this.teamsFactory = LogicalTeams.new, required this.loadTasks, required this.onOpenChat, this.rosterNames = const []});
  final LogicalTeams Function() teamsFactory;
  /// Live roster profile names offered by the team editor.
  final List<String> rosterNames;
  final Future<List<KanbanTask>> Function() loadTasks;
  /// Opens the bot's chat; false when it is not in the live roster.
  final bool Function(String) onOpenChat;

  @override
  State<TeamsScreen> createState() => _TeamsScreenState();
}

class _TeamsScreenState extends State<TeamsScreen> {
  late final LogicalTeams teams;
  late Future<void> loading;
  @override
  void initState() {
    super.initState();
    teams = widget.teamsFactory();
    loading = teams.ensureLoaded();
  }

  @override
  void dispose() {
    teams.dispose();
    super.dispose();
  }

  Future<void> _edit([LogicalTeam? initial]) async {
    final team = await Navigator.of(context).push<LogicalTeam>(MaterialPageRoute(builder: (_) => TeamEditorPage(initial: initial, rosterNames: widget.rosterNames)));
    if (team == null || !mounted) return;
    try {
      if (initial == null) {
        await teams.create(team);
      } else {
        await teams.update(team);
      }
    } on FormatException catch (e) {
      _showError(e.message);
    } on ArgumentError catch (e) {
      _showError(e.toString());
    } on StateError catch (e) {
      _showError(e.message);
    }
  }

  void _showError(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _delete(LogicalTeam team) async {
    final s = Strings.of(context);
    final yes = await showHermesDialog<bool>(
      context: context,
      title: s.rtbTeamsDeleteTitle(team.name),
      message: s.rtbTeamsDeleteMessage,
      actions: [
        HermesDialogAction(label: s.botCancel, value: false, style: HermesDialogActionStyle.cancel),
        HermesDialogAction(key: const ValueKey('team-delete-confirm'), label: s.rtbTeamsDelete, value: true, style: HermesDialogActionStyle.destructive),
      ],
    );
    if (yes != true || !mounted) return;
    try {
      await teams.delete(team.id);
    } on FormatException catch (e) {
      _showError(e.message);
    } on ArgumentError catch (e) {
      _showError(e.toString());
    } on StateError catch (e) {
      _showError(e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(Strings.of(context).rtbTeamsTitle)),
    floatingActionButton: FloatingActionButton.extended(key: const ValueKey('teams-new'), onPressed: _edit, icon: const Icon(Icons.group_add), label: Text(Strings.of(context).rtbTeamsNew)),
    body: FutureBuilder<void>(future: loading, builder: (context, snapshot) {
      if (snapshot.hasError) return Center(child: Text(Strings.of(context).rtbTeamsLoadError));
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      return ListenableBuilder(listenable: teams, builder: (context, _) => ListView.builder(
        itemCount: teams.teams.length + (teams.teams.isEmpty ? 2 : 1),
        itemBuilder: (context, index) {
          if (index == 0) return Padding(padding: const EdgeInsets.all(HermesSpace.x4), child: Text(Strings.of(context).rtbTeamsNotice));
          if (teams.teams.isEmpty) return Padding(key: const ValueKey('teams-empty'), padding: const EdgeInsets.all(HermesSpace.x4), child: Text(Strings.of(context).rtbTeamsEmpty));
          final team = teams.teams[index - 1];
          return ListTile(title: Text(team.name), subtitle: Text(Strings.of(context).rtbTeamsSelected(team.members.length)), trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(key: ValueKey('team-edit-${team.id}'), tooltip: Strings.of(context).rtbTeamsEdit, icon: const Icon(Icons.edit), onPressed: () => _edit(team)),
            IconButton(key: ValueKey('team-delete-${team.id}'), tooltip: Strings.of(context).rtbTeamsDelete, icon: const Icon(Icons.delete_outline), onPressed: () => _delete(team)),
          ]), onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _TeamDetail(team: team, loadTasks: widget.loadTasks, onOpenChat: widget.onOpenChat))));
        },
      ));
    }),
  );
}

class _TeamDetail extends StatefulWidget {
  const _TeamDetail({required this.team, required this.loadTasks, required this.onOpenChat});
  final LogicalTeam team;
  final Future<List<KanbanTask>> Function() loadTasks;
  final bool Function(String) onOpenChat;
  @override
  State<_TeamDetail> createState() => _TeamDetailState();
}

class _TeamDetailState extends State<_TeamDetail> {
  late Future<List<KanbanTask>> tasks;
  String query = '';
  @override
  void initState() {
    super.initState();
    tasks = widget.loadTasks();
  }


  void _open(String name) {
    if (widget.onOpenChat(name)) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).rtbTeamsChatUnavailable(name))));
  }
  @override
  Widget build(BuildContext context) {
    final members = widget.team.members.where((name) => name.toLowerCase().contains(query.toLowerCase())).toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.team.name)),
      body: RefreshIndicator(
        onRefresh: () async {
          final next = widget.loadTasks();
          setState(() { tasks = next; });
          try { await next; } catch (_) { /* FutureBuilder displays the error. */ }
        },
        child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
        SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(Strings.of(context).rtbTeamsNotice),
          ListTile(title: Text(Strings.of(context).rtbTeamsCoordinator(widget.team.coordinator)), trailing: IconButton(tooltip: Strings.of(context).rtbTeamsOpenChat, icon: const Icon(Icons.chat), onPressed: () => _open(widget.team.coordinator))),
          Text(Strings.of(context).rtbTeamsTasks),
          FutureBuilder<List<KanbanTask>>(future: tasks, builder: (context, snapshot) {
            if (snapshot.hasError) return Text(Strings.of(context).rtbTeamsTasksError);
            if (!snapshot.hasData) return const CircularProgressIndicator();
            final names = {widget.team.coordinator.toLowerCase(), ...widget.team.members.map((name) => name.toLowerCase())};
            final matched = snapshot.data!.where((task) => names.contains(task.assignee?.toLowerCase()));
            return Column(children: [for (final task in matched) ListTile(title: Text(task.title), isThreeLine: task.blockReason != null || task.latestSummary != null || task.consecutiveFailures > 0, subtitle: Text(['${task.status} · ${task.assignee}${task.result == null ? '' : ' · ${task.result}'}', if (task.blockReason != null && task.blockReason!.isNotEmpty) task.blockReason!, if (task.latestSummary != null && task.latestSummary!.isNotEmpty) task.latestSummary!, if (task.consecutiveFailures > 0) Strings.of(context).rtbTeamsFailures(task.consecutiveFailures)].join('\n')))]);
          }),
          Text(Strings.of(context).rtbTeamsMembers),
          TextField(decoration: InputDecoration(labelText: Strings.of(context).rtbTeamsSearch), onChanged: (value) => setState(() => query = value)),
        ])),
        SliverList.builder(itemCount: members.length, itemBuilder: (context, index) {
          final name = members[index];
          return ListTile(title: Text(name), trailing: IconButton(tooltip: Strings.of(context).rtbTeamsOpenChat, icon: const Icon(Icons.chat), onPressed: () => _open(name)));
        }),
      ])),
    );
  }
}
