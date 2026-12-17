import 'dart:convert';

import '../models/desktop_control_center.dart';
import '../utils/server_path.dart';
import 'desktop_control_gateway.dart';

/// Aggregates only the projects each profile's own gateway actually returned.
/// Writes never use the synthetic identifier or target an aggregate.
final class AllProfilesProject {
  AllProfilesProject._(this.id, this._members);

  final String id;
  final List<({HermesPinnedProjects scope, ProjectNode project})> _members;

  ProjectNode get overview => _merge(_members);

  Future<ProjectNode?> sessions() async {
    final members = await Future.wait([
      for (final m in _members) () async {
        final detail = await m.scope.projectSessions(m.project.id);
        return (scope: m.scope, project: detail, overview: m.project);
      }(),
    ]);
    if (members.every((m) => m.project == null)) return null;
    return _merge([
      for (final m in members) (scope: m.scope, project: m.project ?? m.overview),
    ]);
  }

  static Future<List<AllProfilesProject>> read(
    Iterable<HermesPinnedProjects> scopes,
  ) async {
    final pages = await Future.wait([
      for (final scope in scopes) () async {
        return (scope: scope, tree: await scope.projectTree());
      }(),
    ]);
    final groups = <String, List<({HermesPinnedProjects scope, ProjectNode project})>>{};
    for (final page in pages) {
      for (final project in page.tree.projects) {
        final path = project.path;
        final key = project.noProject
            ? const ['no-project']
            : isAbsoluteServerPath(path)
            ? ['folder', serverPathKey(path)]
            : ['project', page.scope.profile, project.id];
        groups.putIfAbsent(jsonEncode(key), () => []).add((scope: page.scope, project: project));
      }
    }
    return [for (final entry in groups.entries) AllProfilesProject._(entry.key, entry.value)];
  }

  ProjectNode _merge(List<({HermesPinnedProjects scope, ProjectNode project})> members) {
    final primary = members.firstWhere((m) => !m.project.automatic, orElse: () => members.first).project;
    final repos = <String, List<({String profile, ProjectRepositoryNode repo})>>{};
    final previews = <ProjectSessionPreview>[];
    var lastActive = primary.lastActive;
    var sessionCount = 0;
    for (final member in members) {
      final project = member.project;
      final profile = member.scope.profile;
      if (project.lastActive > lastActive) lastActive = project.lastActive;
      sessionCount += project.sessionCount;
      previews.addAll(project.previewSessions.map((row) => _owned(row, profile)));
      for (final repo in project.repositories) {
        repos.putIfAbsent(repo.id, () => []).add((profile: profile, repo: repo));
      }
    }
    return ProjectNode(
      id: id,
      label: primary.label,
      path: primary.path,
      color: primary.color,
      icon: primary.icon,
      archived: primary.archived,
      automatic: primary.automatic,
      noProject: primary.noProject,
      sessionCount: sessionCount,
      lastActive: lastActive,
      previewSessions: _ordered(previews),
      repositories: repos.values.map(_repository).toList(growable: false),
    );
  }

  static ProjectRepositoryNode _repository(List<({String profile, ProjectRepositoryNode repo})> items) {
    final primary = items.first.repo;
    final lanes = <String, List<({String profile, ProjectLane lane})>>{};
    var count = 0;
    for (final item in items) {
      count += item.repo.sessionCount;
      for (final lane in item.repo.lanes) {
        lanes.putIfAbsent(lane.id, () => []).add((profile: item.profile, lane: lane));
      }
    }
    return ProjectRepositoryNode(
      id: primary.id,
      label: primary.label,
      path: primary.path,
      sessionCount: count,
      lanes: lanes.values.map((items) {
        final primary = items.first.lane;
        return ProjectLane(
          id: primary.id,
          label: primary.label,
          path: primary.path,
          isMain: primary.isMain,
          isKanban: items.any((item) => item.lane.isKanban),
          totalCount: items.fold(0, (total, item) => total + item.lane.totalCount),
          sessions: _ordered([
            for (final item in items)
              ...item.lane.sessions.map((row) => _owned(row, item.profile)),
          ]),
        );
      }).toList(growable: false),
    );
  }

  static List<ProjectSessionPreview> _ordered(List<ProjectSessionPreview> rows) =>
      rows..sort((a, b) => b.lastActive.compareTo(a.lastActive));

  static ProjectSessionPreview _owned(ProjectSessionPreview row, String profile) =>
      ProjectSessionPreview(
        id: row.id,
        title: row.title,
        preview: row.preview,
        lastActive: row.lastActive,
        messageCount: row.messageCount,
        profile: row.profile.isEmpty ? profile : row.profile,
      );
}
