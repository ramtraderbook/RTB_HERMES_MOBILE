import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Phone-only UI metadata, not a Hermes room or authoritative task state.
final class LogicalTeam {
  LogicalTeam({
    required this.id,
    required this.name,
    this.coordinator = 'default',
    required List<String> members,
  }) : members = List.unmodifiable(members);

  final String id;
  final String name;
  final String coordinator;
  final List<String> members;

  /// Names absent from the supplied live roster; unknown profiles remain valid.
  Set<String> unknownNames(Set<String> knownNames) =>
      {coordinator, ...members}.difference(knownNames);

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'coordinator': coordinator,
    'members': members,
  };

  factory LogicalTeam.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final coordinator = json['coordinator'];
    final members = json['members'];
    if (id is! String || name is! String || coordinator is! String ||
        members is! List || members.any((member) => member is! String)) {
      throw const FormatException('Malformed team');
    }
    return LogicalTeam(id: id, name: name, coordinator: coordinator,
        members: members.cast<String>());
  }
}

/// CRUD for logical teams stored on this phone only.
final class LogicalTeams extends ChangeNotifier {
  static const storageKey = 'f6_logical_teams_v1';
  final List<LogicalTeam> _teams = [];
  Future<void>? _loading;
  SharedPreferences? _prefs;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  bool get phoneOnly => true;
  List<LogicalTeam> get teams => List.unmodifiable(_teams);

  Future<void> ensureLoaded() => _loading ??= _load().catchError((Object error, StackTrace stack) {
    _loading = null;
    Error.throwWithStackTrace(error, stack);
  });

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    final decoded = raw == null ? <dynamic>[] : jsonDecode(raw);
    if (decoded is! List || decoded.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Malformed teams');
    }
    final loaded = decoded
        .map((item) => LogicalTeam.fromJson(item as Map<String, dynamic>))
        .toList();
    final ids = <String>{};
    for (final team in loaded) {
      _validate(team);
      if (!ids.add(team.id)) throw const FormatException('Duplicate team id');
    }
    _prefs = prefs;
    _teams
      ..clear()
      ..addAll(loaded);
    if (!_disposed) notifyListeners();
  }

  Future<void> create(LogicalTeam team) async {
    await ensureLoaded();
    _validate(team);
    if (_teams.any((existing) => existing.id == team.id)) {
      throw ArgumentError.value(team.id, 'id', 'already exists');
    }
    await _save([..._teams, team]);
  }

  Future<void> update(LogicalTeam team) async {
    await ensureLoaded();
    _validate(team);
    final index = _teams.indexWhere((existing) => existing.id == team.id);
    if (index < 0) throw ArgumentError.value(team.id, 'id', 'not found');
    final updated = [..._teams]..[index] = team;
    await _save(updated);
  }

  Future<void> delete(String id) async {
    await ensureLoaded();
    final index = _teams.indexWhere((team) => team.id == id);
    if (index < 0) throw ArgumentError.value(id, 'id', 'not found');
    final updated = [..._teams]..removeAt(index);
    await _save(updated);
  }

  void _validate(LogicalTeam team) {
    bool invalid(String value) => value.isEmpty || value.trim() != value;
    if (invalid(team.id) || invalid(team.name) || invalid(team.coordinator)) {
      throw ArgumentError('Team id, name and coordinator must not be blank');
    }
    if (team.members.any(invalid) ||
        team.members.toSet().length != team.members.length) {
      throw ArgumentError('Members must be nonempty and unique');
    }
  }

  Future<void> _save(List<LogicalTeam> updated) async {
    final success = await _prefs!.setString(storageKey, jsonEncode(updated));
    if (!success) throw StateError('Could not persist logical teams');
    _teams
      ..clear()
      ..addAll(updated);
    if (!_disposed) notifyListeners();
  }
}
