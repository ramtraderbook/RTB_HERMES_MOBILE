import 'package:flutter/material.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../theme/app_theme.dart';
import '../../data/fresh_profile.dart';
import '../../data/profile_lifecycle.dart';

/// Confirms a rename and shows Hermes's impact before the official PATCH.
class ProfileRenameSheet extends StatefulWidget {
  final String name;
  final bool isDefault;
  final Set<String> existing;
  final Future<void> Function(String next) rename;

  const ProfileRenameSheet({
    super.key,
    required this.name,
    required this.isDefault,
    required this.rename,
    this.existing = const {},
  });

  @override
  State<ProfileRenameSheet> createState() => _ProfileRenameSheetState();
}

class _ProfileRenameSheetState extends State<ProfileRenameSheet> {
  final _next = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _next.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final s = Strings.of(context);
    try {
      validateProfileRename(
        name: widget.name,
        next: _next.text,
        isDefault: widget.isDefault,
        confirmed: true,
        existing: widget.existing,
      );
    } on CredentialMaterialRejected {
      setState(() => _error = s.f3SecretRejected);
      return;
    } on ProfileNameInvalid {
      setState(() => _error = s.f3InvalidName);
      return;
    } on ProfileNameConflict {
      setState(() => _error = s.f3NameConflict);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.rename(_next.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      final failure = classifyProfileRenameError(error);
      setState(() {
        _error = switch (failure) {
          ProfileRenameFailureKind.conflict => s.f3NameConflict,
          ProfileRenameFailureKind.invalid => s.f3InvalidName,
          ProfileRenameFailureKind.other => error.toString(),
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = Theme.of(context).hermes;
    final displayOnly =
        profileRenameKind(widget.name, isDefault: widget.isDefault) ==
        ProfileRenameKind.displayNameOnly;
    return AlertDialog(
      scrollable: true,
      key: const ValueKey('f3-rename-dialog'),
      title: Text(s.f3Rename),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            displayOnly ? s.f3RenameDefaultImpact : s.f3RenameImpact,
            key: const ValueKey('f3-rename-impact'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('f3-rename-next'),
            controller: _next,
            decoration: InputDecoration(labelText: s.f3FieldName),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const ValueKey('f3-rename-error'),
                style: TextStyle(color: colors.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(s.f3Cancel),
        ),
        TextButton(
          key: const ValueKey('f3-rename-confirm'),
          onPressed: _busy ? null : _confirm,
          child: Text(s.f3RenameConfirm),
        ),
      ],
    );
  }
}
