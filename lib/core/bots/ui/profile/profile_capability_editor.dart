import '../../../design/tokens.dart' show HermesSpace;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../services/bot_profile_client.dart';
import '../../../theme/app_theme.dart';
import '../../data/effective_capabilities.dart';
import '../../data/fresh_profile.dart';

/// Edits SOUL, alias, model, tools, skills, and MCP through the official
/// profile API, then shows the effective describe result.
class ProfileCapabilityEditor extends StatefulWidget {
  final String profile;
  final BotProfileGateway gateway;
  final Future<void> Function(String dataUri)? setAvatar;
  final Set<String>? knownModels;

  const ProfileCapabilityEditor({
    super.key,
    required this.profile,
    required this.gateway,
    this.setAvatar,
    this.knownModels,
  });

  @override
  State<ProfileCapabilityEditor> createState() =>
      _ProfileCapabilityEditorState();
}

class _ProfileCapabilityEditorState extends State<ProfileCapabilityEditor> {
  EffectiveProfile? _effective;
  final _soul = TextEditingController();
  final _alias = TextEditingController();
  final _model = TextEditingController();
  final _provider = TextEditingController();
  final Set<String> _disabledSkills = {};
  final Set<String> _enabledToolsets = {};
  final Set<String> _enabledMcp = {};
  bool _toolsetsDirty = false;
  bool _skillsDirty = false;
  bool _mcpDirty = false;
  bool _authorized = false;
  bool _busy = false;
  String? _error;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _soul.dispose();
    _alias.dispose();
    _model.dispose();
    _provider.dispose();
    super.dispose();
  }

  static String _avatarDataUri(Uint8List bytes) {
    final mime = bytes.length >= 3 &&
            bytes[0] == 0xff &&
            bytes[1] == 0xd8 &&
            bytes[2] == 0xff
        ? 'image/jpeg'
        : bytes.length >= 12 &&
              bytes[0] == 0x52 &&
              bytes[8] == 0x57 &&
              bytes[9] == 0x45 &&
              bytes[10] == 0x42 &&
              bytes[11] == 0x50
        ? 'image/webp'
        : 'image/png';
    return 'data:$mime;base64,${base64Encode(bytes)}';
  }

  Future<void> _load() async {
    try {
      final raw = await widget.gateway.describeBotProfile(widget.profile);
      final parsed = EffectiveProfile.parse(raw);
      if (!mounted) return;
      setState(() {
        _effective = parsed;
        _soul.text = parsed.soul;
        _model.text = parsed.model;
        _provider.text = parsed.provider;
        _disabledSkills
          ..clear()
          ..addAll([
            for (final skill in parsed.skills)
              if (!skill.enabled) skill.name,
          ]);
        _enabledToolsets
          ..clear()
          ..addAll([
            for (final tool in parsed.toolsets)
              if (tool.enabled) tool.name,
          ]);
        _enabledMcp
          ..clear()
          ..addAll([
            for (final server in parsed.mcpServers)
              if (server.enabled) server.name,
          ]);
        _toolsetsDirty = false;
        _skillsDirty = false;
        _mcpDirty = false;
        _authorized = false;
        _loadError = null;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _loadError = error);
    }
  }

  Future<void> _save({required bool authorize}) async {
    final s = Strings.of(context);
    if (containsCredentialMaterial(_soul.text) ||
        containsCredentialMaterial(_alias.text) ||
        containsCredentialMaterial(_model.text) ||
        containsCredentialMaterial(_provider.text)) {
      setState(() => _error = s.f3SecretRejected);
      return;
    }
    final known = widget.knownModels;
    final model = _model.text.trim();
    final provider = _provider.text.trim();
    if ((model.isEmpty) != (provider.isEmpty)) {
      setState(() => _error = s.f3ModelPair);
      return;
    }
    if (model.isNotEmpty && known != null && !known.contains(model)) {
      setState(() => _error = s.f3ModelInvalid);
      return;
    }
    if (_toolsetsDirty && !authorize && !_authorized) {
      setState(() => _error = s.f3ToolsetNotice);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      if (authorize) _authorized = true;
    });
    try {
      final alias = _alias.text.trim();
      if (alias.isNotEmpty) {
        await widget.gateway.patchBotMetadata(widget.profile, {
          'title': alias,
        });
      }
      final changes = officialProfileChanges(
        soul: _soul.text,
        model: model.isEmpty ? null : model,
        provider: provider.isEmpty ? null : provider,
        disabledSkills: _skillsDirty
            ? (_disabledSkills.toList()..sort())
            : null,
        enabledToolsets: _toolsetsDirty
            ? (_enabledToolsets.toList()..sort())
            : null,
        enabledMcpServers: _mcpDirty
            ? (_enabledMcp.toList()..sort())
            : null,
      );
      if (toolsetChangeNeedsAuthorization(
            changes['enabled_toolsets'] as List<String>?,
          ) &&
          !_authorized) {
        throw const ToolsetAuthorizationRequired();
      }
      if (changes.isNotEmpty) {
        await widget.gateway.configureBotProfile(widget.profile, changes);
      }
      await _load();
    } on ToolsetAuthorizationRequired {
      if (mounted) setState(() => _error = s.f3ToolsetNotice);
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = Theme.of(context).hermes;
    final effective = _effective;
    return Scaffold(
      appBar: AppBar(title: Text(s.f3EffectiveTitle)),
      body: effective == null
          ? Center(
              child: _loadError == null
                  ? const CircularProgressIndicator()
                  : Text('$_loadError'),
            )
          : ListView(
              padding: const EdgeInsets.all(HermesSpace.x4),
              children: [
                Text(s.f3EffectiveHint, key: const ValueKey('f3-effective')),
                const SizedBox(height: 8),
                for (final item in effective.all)
                  ListTile(
                    key: ValueKey(
                      'f3-effective-${item.channel}-${item.name}',
                    ),
                    title: Text('${item.channel}: ${item.name}'),
                    trailing: Icon(
                      item.enabled ? Icons.check_circle : Icons.cancel,
                      color: item.enabled ? colors.accent : colors.textSecondary,
                    ),
                  ),
                TextField(
                  key: const ValueKey('f3-soul'),
                  controller: _soul,
                  decoration: InputDecoration(labelText: s.f3FieldSoul),
                  maxLines: 4,
                ),
                TextField(
                  key: const ValueKey('f3-alias'),
                  controller: _alias,
                  decoration: InputDecoration(labelText: s.f3FieldAlias),
                ),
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
                for (final skill in effective.skills)
                  SwitchListTile(
                    key: ValueKey('f3-skill-${skill.name}'),
                    title: Text(skill.name),
                    value: !_disabledSkills.contains(skill.name),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                            _skillsDirty = true;
                            if (value) {
                              _disabledSkills.remove(skill.name);
                            } else {
                              _disabledSkills.add(skill.name);
                            }
                          }),
                  ),
                for (final server in effective.mcpServers)
                  SwitchListTile(
                    key: ValueKey('f3-mcp-${server.name}'),
                    title: Text(server.name),
                    value: _enabledMcp.contains(server.name),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                            _mcpDirty = true;
                            if (value) {
                              _enabledMcp.add(server.name);
                            } else {
                              _enabledMcp.remove(server.name);
                            }
                          }),
                  ),
                for (final tool in effective.toolsets)
                  SwitchListTile(
                    key: ValueKey('f3-toolset-${tool.name}'),
                    title: Text(tool.name),
                    value: _enabledToolsets.contains(tool.name),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                            _toolsetsDirty = true;
                            _authorized = false;
                            if (value) {
                              _enabledToolsets.add(tool.name);
                            } else {
                              _enabledToolsets.remove(tool.name);
                            }
                          }),
                  ),
                if (_error != null)
                  Text(
                    _error!,
                    key: const ValueKey('f3-editor-error'),
                    style: TextStyle(color: colors.error),
                  ),
                if (_toolsetsDirty && !_authorized) ...[
                  Text(
                    s.f3ToolsetNotice,
                    key: const ValueKey('f3-toolset-notice'),
                  ),
                  FilledButton(
                    key: const ValueKey('f3-authorize'),
                    onPressed: _busy ? null : () => _save(authorize: true),
                    child: Text(s.f3Authorize),
                  ),
                ] else
                  FilledButton(
                    key: const ValueKey('f3-save'),
                    onPressed: _busy ? null : () => _save(authorize: false),
                    child: Text(s.f3Save),
                  ),
                if (widget.setAvatar != null)
                  TextButton(
                    key: const ValueKey('f3-avatar'),
                    onPressed: _busy
                        ? null
                        : () async {
                            final picked = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              maxWidth: 1024,
                              maxHeight: 1024,
                            );
                            if (picked == null) return;
                            final bytes = await picked.readAsBytes();
                            await widget.setAvatar!(_avatarDataUri(bytes));
                          },
                    child: Text(s.f3FieldAvatar),
                  ),
              ],
            ),
    );
  }
}
