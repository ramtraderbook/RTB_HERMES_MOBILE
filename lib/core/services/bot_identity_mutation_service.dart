import '../models/agent_profile.dart';
import '../models/bot_visual_identity.dart';
import '../models/profile_pet.dart';
import 'profile_pet_visual_adapter.dart';
import 'tui_gateway_client.dart';

typedef ReadProfilePet = Future<ProfilePetInfo> Function(String profile);
typedef SelectProfilePet = Future<bool> Function(String profile, String slug);
typedef DisableProfilePet = Future<bool> Function(String profile);
typedef MaterializeSelectedProfilePet =
    Future<ProfilePetVisual> Function(String profile, ProfilePetInfo info);

enum BotIdentityMutationStatus { applied, rolledBack, uncertain }

enum BotIdentityMutationStep {
  petSelection,
  petVerification,
  avatarMaterialization,
  avatarUpload,
  botMetadata,
  compensation,
}

String _safeReason(Object error) {
  final raw = error is TuiGatewayRpcError
      ? error.message
      : error is StateError
      ? error.message.toString()
      : error is FormatException
      ? error.message
      : 'Operation failed';
  // Do not display messages containing potential credentials or remote addresses.
  if (RegExp(
    r'://|www\.|\b(?:[a-z0-9-]+\.)+[a-z]{2,}\b|\b(?:\d{1,3}\.){3}\d{1,3}\b|\b(bearer|token|password|secret|credential|api.?key|authorization)\b|[a-z0-9_+/=-]{24,}',
    caseSensitive: false,
  ).hasMatch(raw)) {
    return 'Operation failed';
  }
  final safe = raw.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();
  if (safe.isEmpty) return 'Operation failed';
  return safe.length > 120 ? '${safe.substring(0, 117)}...' : safe;
}

final class BotIdentityMutationResult {
  final BotIdentityMutationStatus status;
  final Object? failure;
  final Object? rollbackFailure;
  final BotIdentityMutationStep? step;
  String? get reason => failure == null ? null : _safeReason(failure!);

  const BotIdentityMutationResult._(
    this.status, {
    this.failure,
    this.rollbackFailure,
    this.step,
  });

  const BotIdentityMutationResult.applied()
    : this._(BotIdentityMutationStatus.applied);

  const BotIdentityMutationResult.rolledBack(
    Object failure, [
    BotIdentityMutationStep? step,
  ]) : this._(
         BotIdentityMutationStatus.rolledBack,
         failure: failure,
         step: step,
       );

  const BotIdentityMutationResult.uncertain(
    Object failure,
    Object rollbackFailure, [
    BotIdentityMutationStep? step,
  ]) : this._(
         BotIdentityMutationStatus.uncertain,
         failure: failure,
         rollbackFailure: rollbackFailure,
         step: step,
       );
}

/// Applies the three server-side stores that make up one Bot Mode identity.
///
/// Hermes deliberately keeps pet selection, the lightweight avatar raster,
/// and `ui_meta['hermes-bots']` in separate RPCs. This coordinator gives the
/// editor one result and compensates every store if a later write fails.
final class BotIdentityMutationService {
  final HermesDesktopProfileAssetsGateway assets;
  final ReadProfilePet readPet;
  final SelectProfilePet selectPet;
  final DisableProfilePet disablePet;
  final MaterializeSelectedProfilePet materializeSelectedPet;

  const BotIdentityMutationService({
    required this.assets,
    required this.readPet,
    required this.selectPet,
    required this.disablePet,
    required this.materializeSelectedPet,
  });

  Future<BotIdentityMutationResult> apply({
    required AgentProfile profile,
    required BotVisualIdentity target,
    String? title,
    required ProfilePetInfo previousPet,
    required AgentProfileAvatar? previousAvatar,
  }) async {
    final profileName = profile.name.trim();
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$').hasMatch(profileName)) {
      throw ArgumentError.value(profile.name, 'profile', 'Invalid profile');
    }
    if (profile.hasAvatar && previousAvatar == null) {
      throw StateError('Cannot snapshot the current profile avatar');
    }

    final previousIdentity = _previousIdentity(profile, previousAvatar);

    var step = BotIdentityMutationStep.petSelection;
    try {
      AgentProfileAvatar? targetAvatar;
      if (target case PetSpriteIdentity(:final slug)) {
        if (!await selectPet(profileName, slug)) {
          throw StateError('Hermes rejected pet selection');
        }
        step = BotIdentityMutationStep.petVerification;
        final selected = await readPet(profileName);
        if (!selected.enabled || selected.slug != slug) {
          throw StateError('Hermes did not activate the selected pet');
        }
        step = BotIdentityMutationStep.avatarMaterialization;
        final visual = await materializeSelectedPet(profileName, selected);
        if (!visual.companion.isRemote ||
            !visual.companion.isValid ||
            visual.companion.slug != slug) {
          throw StateError('Selected pet visual does not match pet.info');
        }
        targetAvatar = AgentProfileAvatar.fromDataUri(
          visual.avatar.toDataUri(),
        );
      } else {
        if (!await disablePet(profileName)) {
          throw StateError('Hermes rejected pet disable');
        }
        step = BotIdentityMutationStep.petVerification;
        if ((await readPet(profileName)).enabled) {
          throw StateError('Hermes kept a pet active');
        }
        targetAvatar = target is ProfileImageIdentity ? target.avatar : null;
      }

      step = BotIdentityMutationStep.avatarUpload;
      if (targetAvatar != null && !_sameAvatar(targetAvatar, previousAvatar)) {
        await assets.setProfileAvatar(
          profile: profileName,
          dataUri: targetAvatar.toDataUri(),
        );
      } else if (targetAvatar == null && previousAvatar != null) {
        await assets.clearProfileAvatar(profileName);
      }

      step = BotIdentityMutationStep.botMetadata;
      await assets.saveProfileBotMeta(
        profile: profileName,
        title: title,
        identity: target,
      );
      return const BotIdentityMutationResult.applied();
    } catch (failure) {
      try {
        // The failing RPC may have reached Hermes before its response was
        // lost, so compensation restores all three stores, not only calls
        // that returned successfully. Asset -> metadata -> pet is deliberate.
        if (previousAvatar != null) {
          await assets.setProfileAvatar(
            profile: profileName,
            dataUri: previousAvatar.toDataUri(),
          );
        } else {
          await assets.clearProfileAvatar(profileName);
        }
        await assets.saveProfileBotMeta(
          profile: profileName,
          title: title == null ? null : (profile.botTitle ?? ''),
          identity: previousIdentity,
        );
        await _restorePet(profileName, previousPet);
        return BotIdentityMutationResult.rolledBack(failure, step);
      } catch (rollbackFailure) {
        return BotIdentityMutationResult.uncertain(
          failure,
          rollbackFailure,
          step,
        );
      }
    }
  }

  BotVisualIdentity _previousIdentity(
    AgentProfile profile,
    AgentProfileAvatar? previousAvatar,
  ) {
    final resolved = BotVisualIdentity.resolve(
      profile,
      ProfilePetInfo.disabled,
      previousAvatar,
    );
    if (resolved != null) return resolved;
    return BotVisualIdentityState.rehydrate(
      profileName: profile.name,
      botMeta: profile.botModeUiMeta,
      hasAvatar: previousAvatar != null,
    ).identity;
  }

  Future<ProfilePetInfo> _selectAndVerify(String profile, String slug) async {
    if (!await selectPet(profile, slug)) {
      throw StateError('Hermes rejected pet selection');
    }
    final current = await readPet(profile);
    if (!current.enabled || current.slug != slug) {
      throw StateError('Hermes did not activate the selected pet');
    }
    return current;
  }

  Future<void> _disableAndVerify(String profile) async {
    if (!await disablePet(profile)) {
      throw StateError('Hermes rejected pet disable');
    }
    final current = await readPet(profile);
    if (current.enabled) {
      throw StateError('Hermes kept a pet active');
    }
  }

  Future<void> _restorePet(String profile, ProfilePetInfo previous) async {
    if (previous.enabled && previous.slug.isNotEmpty) {
      await _selectAndVerify(profile, previous.slug);
    } else {
      await _disableAndVerify(profile);
    }
  }
}

bool _sameAvatar(AgentProfileAvatar left, AgentProfileAvatar? right) {
  if (right == null ||
      left.mimeType != right.mimeType ||
      left.bytes.length != right.bytes.length) {
    return false;
  }
  for (var index = 0; index < left.bytes.length; index++) {
    if (left.bytes[index] != right.bytes[index]) return false;
  }
  return true;
}
