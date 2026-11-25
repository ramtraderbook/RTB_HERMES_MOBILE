import 'fresh_profile.dart';

enum ProfileRenameKind { directory, displayNameOnly }

ProfileRenameKind profileRenameKind(String name, {required bool isDefault}) =>
    name == 'default' || isDefault
    ? ProfileRenameKind.displayNameOnly
    : ProfileRenameKind.directory;

final class ProfileRenameNotConfirmed implements Exception {
  const ProfileRenameNotConfirmed();
}

/// Checks a rename before the official PATCH. Directory renames use the
/// profile slug. `default` only changes the display name, so spaces are
/// allowed and no second profile is created.
void validateProfileRename({
  required String name,
  required String next,
  required bool isDefault,
  required bool confirmed,
  required Set<String> existing,
}) {
  if (!confirmed) throw const ProfileRenameNotConfirmed();
  final trimmed = next.trim();
  if (containsCredentialMaterial(trimmed)) {
    throw const CredentialMaterialRejected();
  }
  if (profileRenameKind(name, isDefault: isDefault) ==
      ProfileRenameKind.displayNameOnly) {
    if (trimmed.isEmpty || trimmed.length > 128) {
      throw const ProfileNameInvalid();
    }
    return;
  }
  if (!profileSlug.hasMatch(trimmed)) throw const ProfileNameInvalid();
  if (trimmed != name && existing.contains(trimmed)) {
    throw const ProfileNameConflict();
  }
}

enum ProfileRenameFailureKind { invalid, conflict, other }

ProfileRenameFailureKind classifyProfileRenameError(Object error) {
  final status = _statusCode(error);
  if (status == 409) return ProfileRenameFailureKind.conflict;
  if (status == 400) return ProfileRenameFailureKind.invalid;
  final text = error.toString().toLowerCase();
  if (text.contains('conflict') ||
      text.contains('already') ||
      text.contains('exists')) {
    return ProfileRenameFailureKind.conflict;
  }
  if (text.contains('invalid')) return ProfileRenameFailureKind.invalid;
  return ProfileRenameFailureKind.other;
}

int? _statusCode(Object error) {
  final dynamic value = error;
  try {
    final code = value.statusCode;
    if (code is int) return code;
  } on Object {
    return null;
  }
  return null;
}

enum ProfileDeleteStatus {
  deleted,
  exportFailed,
  blocked,
  nameMismatch,
  notConfirmed,
}

final class ProfileDeleteResult {
  final ProfileDeleteStatus status;

  /// True only after a successful export followed by DELETE.
  final bool deletedCalled;

  const ProfileDeleteResult(this.status, {this.deletedCalled = false});
}

/// Delete is separate from archive. Export must succeed first. A failed
/// export does not call [delete]. The principal profile is refused.
Future<ProfileDeleteResult> runProfileDelete({
  required String name,
  required String typed,
  required bool confirmed,
  required bool isPrincipal,
  required Future<void> Function() export,
  required Future<void> Function() delete,
}) async {
  if (isPrincipal || name == 'default') {
    return const ProfileDeleteResult(ProfileDeleteStatus.blocked);
  }
  if (!confirmed) {
    return const ProfileDeleteResult(ProfileDeleteStatus.notConfirmed);
  }
  if (typed.trim() != name) {
    return const ProfileDeleteResult(ProfileDeleteStatus.nameMismatch);
  }
  try {
    await export();
  } catch (_) {
    return const ProfileDeleteResult(ProfileDeleteStatus.exportFailed);
  }
  await delete();
  return const ProfileDeleteResult(
    ProfileDeleteStatus.deleted,
    deletedCalled: true,
  );
}
