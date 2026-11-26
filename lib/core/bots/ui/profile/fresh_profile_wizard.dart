import '../../../design/tokens.dart' show HermesSpace;

import 'package:flutter/material.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../theme/app_theme.dart';
import '../../data/fresh_profile.dart';

/// Simple and advanced fresh-profile assistant (S2, S6, S11).
///
/// Saving validates and calls [onSubmit]. It does not send a chat message
/// and has no field for an API key.
class FreshProfileWizard extends StatefulWidget {
  final Future<FreshProfileCreated> Function(FreshProfileRequest request)
  onSubmit;
  final Set<String> existingNames;
  final Set<String>? knownModels;

  const FreshProfileWizard({
    super.key,
    required this.onSubmit,
    this.existingNames = const {},
    this.knownModels,
  });

  @override
  State<FreshProfileWizard> createState() => _FreshProfileWizardState();
}

class _FreshProfileWizardState extends State<FreshProfileWizard> {
  final _name = TextEditingController();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _personality = TextEditingController();
  final _model = TextEditingController();
  final _provider = TextEditingController();
  final _mcp = TextEditingController();
  final _toolsets = TextEditingController();
  bool _advanced = false;
  bool _share = false;
  bool _busy = false;
  String? _error;
  FreshProfileCreated? _created;

  @override
  void dispose() {
    _name.dispose();
    _title.dispose();
    _description.dispose();
    _personality.dispose();
    _model.dispose();
    _provider.dispose();
    _mcp.dispose();
    _toolsets.dispose();
    super.dispose();
  }

  List<String> _csv(TextEditingController controller) => [
    for (final part in controller.text.split(','))
      if (part.trim().isNotEmpty) part.trim(),
  ];

  Future<void> _save() async {
    final request = FreshProfileRequest(
      name: _name.text,
      title: _title.text,
      description: _description.text,
      personality: _personality.text,
      model: _advanced ? _model.text : '',
      provider: _advanced ? _provider.text : '',
      mcpServers: _advanced ? _csv(_mcp) : const [],
      toolsets: _advanced ? _csv(_toolsets) : const [],
      shareCredentials: _advanced && _share,
      shareAcknowledged: _advanced && _share,
      knownModels: widget.knownModels,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      request.validate(widget.existingNames);
      final created = await widget.onSubmit(request);
      if (!mounted) return;
      setState(() => _created = created);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = _message(Strings.of(context), error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Strings s, Object error) => switch (error) {
    SecondOrchestratorRejected() => s.f3SecondOrchestrator,
    ProfileNameInvalid() => s.f3InvalidName,
    ProfileNameConflict() => s.f3NameConflict,
    CredentialMaterialRejected() => s.f3SecretRejected,
    ModelPairRequired() => s.f3ModelPair,
    ModelUnavailable() => s.f3ModelInvalid,
    ShareNotAcknowledged() => s.f3ShareWarning,
    _ => error.toString(),
  };

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = Theme.of(context).hermes;
    final created = _created;
    return Scaffold(
      appBar: AppBar(title: Text(s.f3CreateBot)),
      body: ListView(
        padding: const EdgeInsets.all(HermesSpace.x4),
        children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(s.f3CreateSimple)),
              ButtonSegment(value: true, label: Text(s.f3CreateAdvanced)),
            ],
            selected: {_advanced},
            onSelectionChanged: (value) =>
                setState(() => _advanced = value.single),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('f3-name'),
            controller: _name,
            decoration: InputDecoration(labelText: s.f3FieldName),
          ),
          TextField(
            key: const ValueKey('f3-title'),
            controller: _title,
            decoration: InputDecoration(labelText: s.f3FieldTitle),
          ),
          TextField(
            key: const ValueKey('f3-description'),
            controller: _description,
            decoration: InputDecoration(labelText: s.f3FieldDescription),
          ),
          TextField(
            key: const ValueKey('f3-personality'),
            controller: _personality,
            decoration: InputDecoration(labelText: s.f3FieldPersonality),
            minLines: 2,
            maxLines: 6,
          ),
          if (_advanced) ...[
            TextField(
              key: const ValueKey('f3-model'),
              controller: _model,
              decoration: InputDecoration(labelText: s.f3FieldModel),
            ),
            TextField(
              key: const ValueKey('f3-provider'),
              controller: _provider,
              decoration: InputDecoration(labelText: s.f3FieldProvider),
            ),
            TextField(
              key: const ValueKey('f3-mcp'),
              controller: _mcp,
              decoration: InputDecoration(labelText: s.f3FieldMcp),
            ),
            TextField(
              key: const ValueKey('f3-toolsets'),
              controller: _toolsets,
              decoration: InputDecoration(labelText: s.f3FieldToolsets),
            ),
            CheckboxListTile(
              key: const ValueKey('f3-share'),
              value: _share,
              onChanged: (value) => setState(() => _share = value ?? false),
              title: Text(s.f3ShareCredentials),
              subtitle: Text(s.f3ShareWarning),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: HermesSpace.x3),
              child: Text(
                _error!,
                key: const ValueKey('f3-error'),
                style: TextStyle(color: colors.error),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('f3-create-submit'),
            onPressed: _busy ? null : _save,
            child: Text(s.f3CreateSubmit),
          ),
          if (created != null) ...[
            const SizedBox(height: 16),
            Text(
              s.f3CreatedIdentity(created.name),
              key: const ValueKey('f3-result-name'),
            ),
            Text(
              created.canonicalSessionId == null
                  ? s.f3NoCanonicalChat
                  : '${s.f3CanonicalChat}: ${created.canonicalSessionId}',
              key: const ValueKey('f3-result-chat'),
            ),
            if (created.warnings.isNotEmpty || created.modelError != null)
              Text(
                [
                  s.f3Warnings,
                  ...created.warnings,
                  ?created.modelError,
                ].join('\n'),
                key: const ValueKey('f3-result-warnings'),
              ),
          ],
        ],
      ),
    );
  }
}
