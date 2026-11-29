import '../../../design/tokens.dart' show HermesSpace;

import 'package:flutter/material.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../theme/app_theme.dart';
import '../../data/profile_lifecycle.dart';

/// Separate from archive: impact, typed name, export, then DELETE.
class ProfileDeleteDialog extends StatefulWidget {
  final String name;
  final bool isPrincipal;
  final Future<void> Function() export;
  final Future<void> Function() delete;

  const ProfileDeleteDialog({
    super.key,
    required this.name,
    required this.isPrincipal,
    required this.export,
    required this.delete,
  });

  @override
  State<ProfileDeleteDialog> createState() => _ProfileDeleteDialogState();
}

class _ProfileDeleteDialogState extends State<ProfileDeleteDialog> {
  final _typed = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final s = Strings.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await runProfileDelete(
      name: widget.name,
      typed: _typed.text,
      confirmed: true,
      isPrincipal: widget.isPrincipal,
      export: widget.export,
      delete: widget.delete,
    );
    if (!mounted) return;
    final status = result.status;
    if (status == ProfileDeleteStatus.deleted) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _error = switch (status) {
        ProfileDeleteStatus.exportFailed => s.f3DeleteExportFailed,
        ProfileDeleteStatus.blocked => s.f3DeleteBlocked,
        ProfileDeleteStatus.nameMismatch ||
        ProfileDeleteStatus.notConfirmed ||
        ProfileDeleteStatus.deleted => s.f3DeleteTypeName(widget.name),
      };
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = Theme.of(context).hermes;
    return Dialog(
      key: const ValueKey('f3-delete-dialog'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HermesSpace.x6, HermesSpace.x6, HermesSpace.x6, HermesSpace.x4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(s.f3Delete, style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 16),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(s.f3DeleteImpact, key: const ValueKey('f3-delete-impact')),
                        const SizedBox(height: 12),
                        TextField(
                          key: const ValueKey('f3-delete-typed'),
                          controller: _typed,
                          decoration: InputDecoration(
                            labelText: s.f3DeleteTypeName(widget.name),
                          ),
                        ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: HermesSpace.x2),
                            child: Text(
                              _error!,
                              key: const ValueKey('f3-delete-error'),
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                  child: Text(s.f3Cancel),
                ),
                TextButton(
                  key: const ValueKey('f3-delete-confirm'),
                  onPressed: _busy ? null : _confirm,
                  child: Text(s.f3DeleteConfirm),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
