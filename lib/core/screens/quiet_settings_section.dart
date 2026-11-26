import '../design/schedule_builder.dart' show showHermesTimePicker;
import '../design/tokens.dart' show HermesSpace;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../services/notifications/quiet_policy.dart';

/// Phone-only silence settings: quiet hours and muted bots. Silenced notices
/// are still posted (no sound or vibration) and stay in the inbox; failures
/// and approval requests always alert.
class QuietSettingsSection extends StatefulWidget {
  const QuietSettingsSection({super.key, required this.prefs});

  final SharedPreferences prefs;

  @override
  State<QuietSettingsSection> createState() => _QuietSettingsSectionState();
}

class _QuietSettingsSectionState extends State<QuietSettingsSection> {
  late final QuietPolicy _policy = QuietPolicy(widget.prefs);
  final _bot = TextEditingController();

  @override
  void dispose() {
    _bot.dispose();
    super.dispose();
  }

  String _fmt(int minute) => MaterialLocalizations.of(context)
      .formatTimeOfDay(TimeOfDay(hour: minute ~/ 60, minute: minute % 60), alwaysUse24HourFormat: true);

  Future<void> _pick({required bool start}) async {
    final current = start ? _policy.quietStartMinute : _policy.quietEndMinute;
    final picked = await showHermesTimePicker(
      context,
      TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (picked == null || !mounted) return;
    final m = picked.hour * 60 + picked.minute;
    await _policy.setQuietHours(
      enabled: _policy.quietHoursEnabled,
      startMinute: start ? m : _policy.quietStartMinute,
      endMinute: start ? _policy.quietEndMinute : m,
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _addBot() async {
    final name = _bot.text.trim();
    if (name.isEmpty) return;
    await _policy.setProfileMuted(name, true);
    if (!mounted) return;
    _bot.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final muted = _policy.mutedProfiles.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: HermesSpace.x2),
          child: Text(s.rtbQuietNote, key: const ValueKey('quiet-note'), style: Theme.of(context).textTheme.bodySmall),
        ),
        SwitchListTile(
          key: const ValueKey('quiet-hours-switch'),
          title: Text(s.rtbQuietHours),
          value: _policy.quietHoursEnabled,
          onChanged: (on) async {
            await _policy.setQuietHours(
              enabled: on,
              startMinute: _policy.quietStartMinute,
              endMinute: _policy.quietEndMinute,
            );
            if (!mounted) return;
            setState(() {});
          },
        ),
        ListTile(
          key: const ValueKey('quiet-start'),
          title: Text(s.rtbQuietFrom),
          trailing: Text(_fmt(_policy.quietStartMinute)),
          enabled: _policy.quietHoursEnabled,
          onTap: () => _pick(start: true),
        ),
        ListTile(
          key: const ValueKey('quiet-end'),
          title: Text(s.rtbQuietUntil),
          trailing: Text(_fmt(_policy.quietEndMinute)),
          enabled: _policy.quietHoursEnabled,
          onTap: () => _pick(start: false),
        ),
        ListTile(title: Text(s.rtbQuietMutedBots)),
        for (final name in muted)
          ListTile(
            key: ValueKey('quiet-muted-$name'),
            title: Text(name),
            trailing: IconButton(
              key: ValueKey('quiet-unmute-$name'),
              tooltip: s.rtbQuietUnmute,
              icon: const Icon(Icons.notifications_active_outlined),
              onPressed: () async {
                await _policy.setProfileMuted(name, false);
                if (!mounted) return;
                setState(() {});
              },
            ),
          ),
        Row(children: [
          Expanded(
            child: TextField(
              key: const ValueKey('quiet-bot-field'),
              controller: _bot,
              decoration: InputDecoration(labelText: s.rtbQuietBotProfile),
              onSubmitted: (_) => _addBot(),
            ),
          ),
          IconButton(
            key: const ValueKey('quiet-bot-add'),
            tooltip: s.rtbQuietMute,
            icon: const Icon(Icons.notifications_off_outlined),
            onPressed: _addBot,
          ),
        ]),
      ],
    );
  }
}
