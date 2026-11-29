/// One capability Hermes reports as actually enabled for this profile.
final class EffectiveCapability {
  final String channel;
  final String name;
  final bool enabled;

  const EffectiveCapability({
    required this.channel,
    required this.name,
    required this.enabled,
  });
}

/// `profiles.describe` as the editor shows it: effective skills, toolsets,
/// and MCP, not the unsaved form.
final class EffectiveProfile {
  final String name;
  final String description;
  final String soul;
  final String model;
  final String provider;
  final bool toolsetsPinned;
  final bool restartRequired;
  final bool newSessionRequired;
  final List<EffectiveCapability> skills;
  final List<EffectiveCapability> toolsets;
  final List<EffectiveCapability> mcpServers;

  const EffectiveProfile({
    required this.name,
    this.description = '',
    this.soul = '',
    this.model = '',
    this.provider = '',
    this.toolsetsPinned = false,
    this.restartRequired = false,
    this.newSessionRequired = false,
    this.skills = const [],
    this.toolsets = const [],
    this.mcpServers = const [],
  });

  bool get needsSessionNotice => restartRequired || newSessionRequired;

  List<EffectiveCapability> get all => [...skills, ...toolsets, ...mcpServers];

  factory EffectiveProfile.parse(Map<String, dynamic> json) {
    final modelPin = json['model'];
    var model = '';
    var provider = '';
    if (modelPin is String) {
      model = modelPin;
    } else if (modelPin is Map) {
      final rawModel = modelPin['model'] ?? modelPin['name'];
      final rawProvider = modelPin['provider'];
      if (rawModel is String) model = rawModel;
      if (rawProvider is String) provider = rawProvider;
    }
    if (json['provider'] is String && provider.isEmpty) {
      provider = json['provider'] as String;
    }
    return EffectiveProfile(
      name: json['name'] is String ? json['name'] as String : '',
      description: json['description'] is String
          ? json['description'] as String
          : '',
      soul: json['soul'] is String ? json['soul'] as String : '',
      model: model,
      provider: provider,
      toolsetsPinned: json['toolsets_pinned'] == true,
      restartRequired: json['restart_required'] == true,
      newSessionRequired:
          json['new_session_required'] == true ||
          json['session_required'] == true,
      skills: _entries(json['skills'], 'skill'),
      toolsets: _entries(json['toolsets'], 'toolset'),
      mcpServers: _entries(json['mcp_servers'], 'mcp'),
    );
  }

  static List<EffectiveCapability> _entries(Object? raw, String channel) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map && item['name'] is String)
          EffectiveCapability(
            channel: channel,
            name: item['name'] as String,
            enabled: item['enabled'] != false,
          ),
    ];
  }
}

/// Toolset writes go through `profiles.configure` and can require a new
/// session or a restart. The editor must not apply them until the user
/// accepts that notice.
bool toolsetChangeNeedsAuthorization(List<String>? enabledToolsets) =>
    enabledToolsets != null;

final class ToolsetAuthorizationRequired implements Exception {
  const ToolsetAuthorizationRequired();
}

/// Official `profiles.configure` keys only. YAML is not written.
Map<String, dynamic> officialProfileChanges({
  String? description,
  String? soul,
  String? model,
  String? provider,
  List<String>? disabledSkills,
  List<String>? enabledToolsets,
  List<String>? enabledMcpServers,
}) {
  final changes = <String, dynamic>{
    'description': ?description,
    'soul': ?soul,
    'model': ?model,
    'provider': ?provider,
    'disabled_skills': ?disabledSkills,
    'enabled_toolsets': ?enabledToolsets,
    'enabled_mcp_servers': ?enabledMcpServers,
  };
  const forbidden = {'yaml', 'api_key', 'secret', 'token', 'password'};
  if (changes.keys.any(forbidden.contains)) {
    throw const FormatException('Unsupported profile change');
  }
  return changes;
}
