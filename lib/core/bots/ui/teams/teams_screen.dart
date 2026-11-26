import 'package:flutter/material.dart';

import '../../../models/kanban.dart';
import '../../../services/kanban_client.dart';
import '../../state/logical_teams.dart';

/// Loads the current authoritative Kanban board, without copying task state.
Future<List<KanbanTask>> loadTeamTasks(KanbanClient client) async {
  final board = await client.getCurrentBoard();
  return [for (final column in board.columns) ...column.tasks];
}

class TeamsScreen extends StatefulWidget {
  const TeamsScreen({super.key, required this.teams, required this.loadTasks, required this.onOpenChat});
  final LogicalTeams teams;
  final Future<List<KanbanTask>> Function() loadTasks;
  final void Function(String) onOpenChat;

  @override
  State<TeamsScreen> createState() => _TeamsScreenState();
}

class _TeamsScreenState extends State<TeamsScreen> {
  late Future<void> loading;
  @override
  void initState() {
    super.initState();
    loading = widget.teams.ensureLoaded();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Teams')),
    body: FutureBuilder<void>(future: loading, builder: (context, snapshot) {
      if (snapshot.hasError) return const Center(child: Text('Unable to load teams'));
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      return ListenableBuilder(listenable: widget.teams, builder: (context, _) => ListView.builder(
        itemCount: widget.teams.teams.length,
        itemBuilder: (context, index) {
          final team = widget.teams.teams[index];
          return ListTile(title: Text(team.name), onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _TeamDetail(team: team, loadTasks: widget.loadTasks, onOpenChat: widget.onOpenChat))));
        },
      ));
    }),
  );
}

class _TeamDetail extends StatefulWidget {
  const _TeamDetail({required this.team, required this.loadTasks, required this.onOpenChat});
  final LogicalTeam team;
  final Future<List<KanbanTask>> Function() loadTasks;
  final void Function(String) onOpenChat;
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

  @override
  Widget build(BuildContext context) {
    final members = widget.team.members.where((name) => name.toLowerCase().contains(query.toLowerCase())).toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.team.name)),
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Phone-only UI metadata. Native rooms have a limit of 2–6 members; larger teams coordinate through Hermes General and Kanban.'),
          Text('Coordinator: ${widget.team.coordinator}'),
          const Text('Kanban tasks (matched by member assignee)'),
          FutureBuilder<List<KanbanTask>>(future: tasks, builder: (context, snapshot) {
            if (snapshot.hasError) return const Text('Unable to load tasks');
            if (!snapshot.hasData) return const CircularProgressIndicator();
            final matched = snapshot.data!.where((task) => widget.team.members.contains(task.assignee));
            return Column(children: [for (final task in matched) ListTile(title: Text(task.title), subtitle: Text('${task.status} · ${task.assignee}${task.result == null ? '' : ' · ${task.result}'}'))]);
          }),
          const Text('Members'),
          TextField(decoration: const InputDecoration(labelText: 'Search members'), onChanged: (value) => setState(() => query = value)),
        ])),
        SliverList.builder(itemCount: members.length, itemBuilder: (context, index) {
          final name = members[index];
          return ListTile(title: Text(name), trailing: IconButton(tooltip: 'Open chat', icon: const Icon(Icons.chat), onPressed: () => widget.onOpenChat(name)));
        }),
      ]),
    );
  }
}
