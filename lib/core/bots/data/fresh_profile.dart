import '../../models/agent_profile.dart';
import '../../models/desktop_model_catalog.dart';

/// A credential-shaped value in a field the user can type. Fresh create,
/// rename, and the editor refuse these. Secrets are not profile text and
/// are never sent as an ordinary message.
final RegExp credentialMaterial = RegExp(
  r'(api[_-]?key|secret|password|token)\s*[:=]|sk-[A-Za-z0-9]{8,}|Bearer\s+\S+',
  caseSensitive: false,
);

bool containsCredentialMaterial(String value) =>
    credentialMaterial.hasMatch(value);

/// Models `model.options` says this connection can use.
Set<String> availableModelIds(DesktopModelCatalog catalog) {
  final ids = <String>{};
  for (final provider in catalog.providers) {
    final blocked = provider.unavailableModels.toSet();
    for (final id in provider.models) {
      if (!blocked.contains(id)) ids.add(id);
    }
  }
  return ids;
}

/// Same slug Hermes accepts for a profile directory name.
final RegExp profileSlug = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

final class SecondOrchestratorRejected implements Exception {
  const SecondOrchestratorRejected();
}

final class ProfileNameInvalid implements Exception {
  const ProfileNameInvalid();
}

final class ProfileNameConflict implements Exception {
  const ProfileNameConflict();
}

final class CredentialMaterialRejected implements Exception {
  const CredentialMaterialRejected();
}

final class ModelPairRequired implements Exception {
  const ModelPairRequired();
}

final class ModelUnavailable implements Exception {
  const ModelUnavailable();
}

final class ShareNotAcknowledged implements Exception {
  const ShareNotAcknowledged();
}

/// What the creation assistant collects. Simple mode leaves the advanced
/// fields empty and never shares credentials.
final class FreshProfileRequest {
  final String name;
  final String title;
  final String description;
  final String personality;
  final String model;
  final String provider;
  final List<String> mcpServers;
  final List<String> toolsets;
  final bool shareCredentials;

  /// Advanced mode sets this only after the credential warning is shown
  /// and the user opts in.
  final bool shareAcknowledged;

  /// When set, [model] must be one of these available, configured models.
  final Set<String>? knownModels;

  const FreshProfileRequest({
    required this.name,
    this.title = '',
    this.description = '',
    this.personality = '',
    this.model = '',
    this.provider = '',
    this.mcpServers = const [],
    this.toolsets = const [],
    this.shareCredentials = false,
    this.shareAcknowledged = false,
    this.knownModels,
  });

  String get _name => name.trim();
  String get _title => title.trim();
  String get _description => description.trim();
  String get _personality => personality.trim();
  String get _model => model.trim();
  String get _provider => provider.trim();

  void validate(Set<String> existingNames) {
    if (_name == 'default') throw const SecondOrchestratorRejected();
    if (!profileSlug.hasMatch(_name)) throw const ProfileNameInvalid();
    if (existingNames.contains(_name)) throw const ProfileNameConflict();
    if (_title.length > 128) throw const ProfileNameInvalid();
    for (final value in [
      _name,
      _title,
      _description,
      _personality,
      _model,
      _provider,
      ...mcpServers,
      ...toolsets,
    ]) {
      if (containsCredentialMaterial(value)) {
        throw const CredentialMaterialRejected();
      }
    }
    final modelSet = _model.isNotEmpty;
    final providerSet = _provider.isNotEmpty;
    if (modelSet != providerSet) throw const ModelPairRequired();
    final known = knownModels;
    if (modelSet && known != null && !known.contains(_model)) {
      throw const ModelUnavailable();
    }
    if (shareCredentials && !shareAcknowledged) {
      throw const ShareNotAcknowledged();
    }
    for (final id in [...mcpServers, ...toolsets]) {
      final token = id.trim();
      if (token.isEmpty || token.length > 64 || token.contains(' ')) {
        throw const ProfileNameInvalid();
      }
    }
  }

  /// Wire body for `profiles.create` / `POST /api/profiles`.
  ///
  /// Fresh: no `clone_from`, `clone_from_default` false, skills not copied,
  /// credentials not mirrored unless advanced mode acknowledged the warning.
  Map<String, dynamic> body() {
    final mcp = [
      for (final name in mcpServers)
        if (name.trim().isNotEmpty) name.trim(),
    ];
    return {
      'name': _name,
      'clone_from_default': false,
      'no_skills': true,
      'keep_skills': false,
      'mirror_credentials': shareCredentials,
      'share_auth': shareCredentials,
      if (_description.isNotEmpty) 'description': _description,
      if (_personality.isNotEmpty) 'soul': _personality,
      if (_model.isNotEmpty) 'model': _model,
      if (_provider.isNotEmpty) 'provider': _provider,
      if (mcp.isNotEmpty) 'mcp_servers': mcp,
    };
  }
}

final class FreshProfileCreated {
  final String name;
  final bool modelSet;
  final String? modelError;
  final List<String> warnings;
  final String? canonicalSessionId;

  const FreshProfileCreated({
    required this.name,
    required this.modelSet,
    required this.modelError,
    required this.warnings,
    required this.canonicalSessionId,
  });
}

/// Official writes the wizard needs. RPC and the dashboard REST client both
/// adapt to this. There is no chat send on this path.
final class FreshProfileTransport {
  final Future<Set<String>> Function() listNames;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> body)
  create;
  final Future<void> Function(String name, String title) setTitle;
  final Future<Map<String, dynamic>> Function(String name, List<String> toolsets)
  setToolsets;
  final Future<List<Map<String, dynamic>>> Function() listRows;

  const FreshProfileTransport({
    required this.listNames,
    required this.create,
    required this.setTitle,
    required this.setToolsets,
    required this.listRows,
  });
}

List<String> profileWarningLines(Object? raw) {
  if (raw is! List) return const [];
  final lines = <String>[];
  for (final item in raw) {
    if (item is String && item.trim().isNotEmpty) {
      lines.add(item.trim());
    } else if (item is Map && item['message'] is String) {
      final message = (item['message'] as String).trim();
      if (message.isNotEmpty) lines.add(message);
    }
  }
  return lines;
}

String? canonicalSessionIdOf(Map<String, dynamic> row) {
  final raw = row['canonical_session'];
  if (raw is! Map) return null;
  try {
    return AgentProfileSessionSummary.tryParse(raw)?.id;
  } on Object {
    return null;
  }
}

Future<FreshProfileCreated> submitFreshProfile(
  FreshProfileRequest request,
  FreshProfileTransport transport,
) async {
  final existing = await transport.listNames();
  request.validate(existing);
  final result = await transport.create(request.body());
  if (result['ok'] == false ||
      (result['name'] is! String && result['ok'] != true)) {
    throw StateError('Profile was not created');
  }
  final name = result['name'] is String
      ? result['name'] as String
      : request.name.trim();
  final warnings = profileWarningLines(result['warnings']);
  final modelError = result['model_error'];
  if (request.toolsets.isNotEmpty) {
    final configured = await transport.setToolsets(name, [
      for (final tool in request.toolsets) tool.trim(),
    ]);
    warnings.addAll(profileWarningLines(configured['warnings']));
  }
  final title = request.title.trim();
  if (title.isNotEmpty) {
    await transport.setTitle(name, title);
  }
  String? canonical;
  for (final row in await transport.listRows()) {
    if (row['name'] == name) {
      canonical = canonicalSessionIdOf(row);
      break;
    }
  }
  return FreshProfileCreated(
    name: name,
    modelSet: result['model_set'] == true,
    modelError: modelError is String && modelError.trim().isNotEmpty
        ? modelError.trim()
        : null,
    warnings: List.unmodifiable(warnings),
    canonicalSessionId: canonical,
  );
}
