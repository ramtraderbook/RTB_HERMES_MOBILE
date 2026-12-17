import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/desktop_session_config.dart';
import '../../services/tui_gateway_client.dart';
import 'bot_chat_target.dart';

/// The optional gateway operations used only after creating a bot.
abstract class HermesBotIntroGateway
    implements
        BotChatTitleLookup,
        HermesDesktopConfiguredSessionLifecycleGateway,
        HermesDesktopSessionTitleGateway {
  /// `setup.runtime_check {profile}`: true only on an explicit `ok: false`.
  Future<bool> botNeedsModel(String profile);

  Future<void> submitPrompt(String runtimeSessionId, String text);
}

/// Desktop's readiness probe: a missing or failed probe allows the intro.
Future<bool> newBotNeedsModel(
  HermesBotIntroGateway gateway,
  String profile,
) async {
  try {
    return await gateway.botNeedsModel(profile);
  } catch (error) {
    debugPrint('New bot: model check unavailable for $profile: $error');
    return false;
  }
}

/// Desktop's New Agent `createCanonicalChat(slug, {kickoff})` flow.
/// Returns the new stored id, or null to let the caller resolve the chat
/// normally. The intro is submitted at most once, even if its reply is lost.
/// Submit before opening so the resuming chat can read the turn and prompt.
Future<String?> introduceNewBot(
  HermesBotIntroGateway gateway, {
  required String profile,
  required bool kickoff,
  required String intro,
  Duration openAfter = const Duration(seconds: 10),
  Future<void> Function(String storedSessionId)? untitled,
}) async {
  try {
    // Never fork the canonical chat if the registry is unavailable.
    if (await gateway.findBotChatByTitle(profile) != null) return null;
    final session = await gateway.createForFirstSubmitConfigured(
      profile: profile,
      config: const DesktopSessionCreateConfig(
        title: botChatTitle,
        hidden: true,
        followProfileConfig: true,
      ),
    );
    var titled = false;
    try {
      await gateway.setSessionTitle(session.runtimeSessionId, botChatTitle);
      titled = true;
    } catch (error) {
      if ('$error'.toLowerCase().contains('already in use') &&
          await gateway.findBotChatByTitle(profile) != null) {
        return null;
      }
      // On older gateways a permitted intro keeps the untitled chat alive.
      debugPrint('New bot: Bot Chat title not written for $profile: $error');
    }
    // A bot that still needs a model must not receive the intro, even if
    // the session title could not be saved.
    if (!kickoff) return session.storedSessionId;
    final accepted = await gateway
        .submitPrompt(session.runtimeSessionId, intro)
        .then(
          (_) => true,
          onError: (Object error) {
            debugPrint('New bot: intro not confirmed for $profile: $error');
            return false;
          },
        )
        .timeout(openAfter, onTimeout: () => false);
    if (!titled && accepted && untitled != null) {
      try {
        await untitled(session.storedSessionId);
      } catch (error) {
        debugPrint('New bot: Bot Chat pin not kept for $profile: $error');
      }
    }
    return titled || accepted ? session.storedSessionId : null;
  } catch (error) {
    debugPrint('New bot: Bot Chat not prepared for $profile: $error');
    return null;
  }
}
