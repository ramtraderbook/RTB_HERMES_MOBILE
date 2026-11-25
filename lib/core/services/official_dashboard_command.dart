// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright (c) 2026 XPeta Lab

import 'hermes_setup_commands.dart';

/// The one line that makes Hermes' own Dashboard reachable from the phone:
/// `hermes dashboard` listens on 127.0.0.1:9119 unless told otherwise, and
/// `--host 0.0.0.0` opens it to the network (hermes-agent
/// `hermes_cli/subcommands/dashboard.py`). Any bind outside loopback needs a
/// sign-in; from a terminal the first start offers to create a user name and
/// a password (`hermes_cli/main_dashboard.py`, `_maybe_setup_dashboard_auth_interactively`).
///
/// Shown as text to run on the computer where Hermes lives; the app never
/// runs it. Every screen that shows or copies it reads it from here.
// RTB: loopback-safe guidance; expose it privately with Tailscale Serve HTTPS
// (docs/f0-change-and-rollback-plan.md, Batch C), never on all interfaces.
const String kOfficialDashboardCommand = 'hermes dashboard';

/// Clears the stored Dashboard password, stops a Dashboard that is already
/// running, then starts it again from a terminal so it asks for a new one.
/// `hermes config unset` needs no quoting (an empty argument is lost in some
/// shells); with no password the provider is not registered. The running
/// process keeps the old hash in memory and `hermes dashboard` exits with
/// "already running" before asking, hence `--stop`
/// (`hermes_cli/main.py` `_attach_to_host_backend`, `main_dashboard.py`,
/// `plugins/dashboard_auth/basic/__init__.py`). The session `secret` stays.
const String kOfficialDashboardResetCommand =
    'hermes config unset dashboard.basic_auth.password_hash\n'
    'hermes dashboard --stop\n'
    '$kOfficialDashboardCommand';

/// Local Dashboard command; never downloads or runs an installer.
String dashboardSetupCommand(SetupHostSystem system) => kOfficialDashboardCommand;
