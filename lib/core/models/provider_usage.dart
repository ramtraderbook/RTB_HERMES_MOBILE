import 'package:flutter/foundation.dart';

/// Whether a window caps the whole login or only one model family
/// (`scope` of `ProviderUsageWindow`, Hermes `agent/account_usage.py`).
enum ProviderUsageScope { account, model }

/// `state` of one pooled account (`ProviderUsageAccount`, Hermes
/// `hermes_cli/inventory.py::_pool_usage_accounts`).
enum ProviderUsageState { ready, limited, unknown, unavailable }

/// How the picker heading shows usage (`display_mode` of `usage`).
enum ProviderUsageDisplayMode { lowOnly, persistent }

/// One model's share of the provider's usage so far (`model_shares`).
@immutable
class ProviderUsageShare {
  const ProviderUsageShare({required this.modelId, required this.percent});

  final String modelId;

  /// 0..100: a proportion of one allowance, not a per-model cap.
  final double percent;

  static ProviderUsageShare? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['model_id'];
    final percent = raw['percent'];
    if (id is! String || id.trim().isEmpty) return null;
    if (percent is! num || !percent.isFinite) return null;
    return ProviderUsageShare(
      modelId: id.trim(),
      percent: percent.toDouble().clamp(0, 100).toDouble(),
    );
  }
}

/// One subscription window of `usage` in `/api/model/options`.
@immutable
class ProviderUsageWindow {
  const ProviderUsageWindow({
    required this.label,
    required this.usedPercent,
    this.resetsAt,
    this.scope = ProviderUsageScope.account,
  });

  final String label;

  /// 0..100.
  final double usedPercent;
  final DateTime? resetsAt;
  final ProviderUsageScope scope;

  /// A window Hermes sent whole, or null (anything else is ignored).
  static ProviderUsageWindow? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final label = raw['label'];
    final used = raw['used_percent'];
    if (label is! String || label.trim().isEmpty) return null;
    if (used is! num || !used.isFinite) return null;
    final scope = switch (raw['scope']) {
      null || 'account' => ProviderUsageScope.account,
      'model' => ProviderUsageScope.model,
      _ => null,
    };
    if (scope == null) return null;
    final at = raw['resets_at'];
    return ProviderUsageWindow(
      label: label.trim(),
      usedPercent: used.toDouble().clamp(0, 100).toDouble(),
      resetsAt: at is String ? DateTime.tryParse(at.trim()) : null,
      scope: scope,
    );
  }
}

/// One account of a multi-entry credential pool. [id] is Hermes' stable
/// non-secret identity; [label] may be empty.
@immutable
class ProviderUsageAccount {
  const ProviderUsageAccount({
    required this.id,
    required this.state,
    this.label = '',
    this.windows = const [],
    this.resetsAt,
  });

  final String id;
  final String label;
  final ProviderUsageState state;
  final List<ProviderUsageWindow> windows;
  final DateTime? resetsAt;

  static ProviderUsageAccount? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.trim().isEmpty) return null;
    // A state Console does not know is "unknown": never a gauge.
    final state = switch (raw['state']) {
      'ready' => ProviderUsageState.ready,
      'limited' => ProviderUsageState.limited,
      'unavailable' => ProviderUsageState.unavailable,
      _ => ProviderUsageState.unknown,
    };
    final label = raw['label'];
    final at = raw['resets_at'];
    return ProviderUsageAccount(
      id: id.trim(),
      label: label is String ? label.trim() : '',
      state: state,
      windows: ProviderUsage._windows(raw['windows']),
      resetsAt: at is String ? DateTime.tryParse(at.trim()) : null,
    );
  }
}

/// `usage` of one provider row in `/api/model/options`: [windows] for a
/// single-account provider, [accounts] (and no windows) for a pool.
@immutable
class ProviderUsage {
  const ProviderUsage({
    this.windows = const [],
    this.accounts = const [],
    this.onDemand,
    this.unavailable,
    this.modelShares = const [],
    this.displayMode,
    this.precision,
    this.warnUsedPercent,
    this.dangerUsedPercent,
    this.showUnavailable,
    this.summaryLabel,
    this.pickerSourced = false,
  });

  static const _maxWindows = 16;
  static const _maxAccounts = 32;
  static const _maxShares = 64;

  final List<ProviderUsageWindow> windows;
  final List<ProviderUsageAccount> accounts;

  /// Read only by the open picker's `picker_usage` request.
  final bool? onDemand;

  /// Hermes could not read this provider's usage.
  final bool? unavailable;

  /// Per-model proportions of the same allowance.
  final List<ProviderUsageShare> modelShares;

  /// `low_only` hides the heading under the warn threshold.
  final ProviderUsageDisplayMode? displayMode;

  /// Decimal digits for the percent figure.
  final int? precision;
  final double? warnUsedPercent;
  final double? dangerUsedPercent;

  /// Whether an [unavailable] row is worth showing.
  final bool? showUnavailable;

  /// Server-provided label for the usage heading.
  final String? summaryLabel;

  /// True only for a row returned by the open sheet's `picker_usage` read.
  final bool pickerSourced;

  ProviderUsage markPickerSourced() => pickerSourced
      ? this
      : ProviderUsage(
          windows: windows,
          accounts: accounts,
          onDemand: onDemand,
          unavailable: unavailable,
          modelShares: modelShares,
          displayMode: displayMode,
          precision: precision,
          warnUsedPercent: warnUsedPercent,
          dangerUsedPercent: dangerUsedPercent,
          showUnavailable: showUnavailable,
          summaryLabel: summaryLabel,
          pickerSourced: true,
        );

  /// Whether this usage carries any 1.0.4 picker display metadata. Legacy
  /// catalog usage (only windows/accounts) keeps today's sheet untouched.
  bool get hasPickerDisplay =>
      onDemand != null ||
      unavailable != null ||
      modelShares.isNotEmpty ||
      displayMode != null ||
      precision != null ||
      warnUsedPercent != null ||
      dangerUsedPercent != null ||
      showUnavailable != null ||
      summaryLabel != null;

  /// Fullest account-scoped window, or the sum of model shares when Hermes
  /// sent shares without windows.
  double? get usedPercent {
    double? fullest;
    void consider(Iterable<ProviderUsageWindow> rows) {
      for (final window in rows) {
        if (window.scope == ProviderUsageScope.account &&
            (fullest == null || window.usedPercent > fullest!)) {
          fullest = window.usedPercent;
        }
      }
    }

    consider(windows);
    for (final account in accounts) {
      consider(account.windows);
    }
    if (fullest != null) return fullest;
    if (modelShares.isNotEmpty) {
      final total = modelShares.fold<double>(0, (sum, s) => sum + s.percent);
      return total.clamp(0, 100).toDouble();
    }
    return null;
  }

  double? shareFor(String modelId) {
    final wanted = modelId.trim();
    if (wanted.isEmpty) return null;
    for (final share in modelShares) {
      if (share.modelId == wanted) return share.percent;
    }
    return null;
  }

  /// Whether the open model picker shows this provider's usage indicator.
  bool get visibleInPicker {
    if (!hasPickerDisplay && !pickerSourced) return false;
    if (unavailable == true) {
      if (showUnavailable == false) return false;
      return showUnavailable == true || pickerSourced;
    }
    final percent = usedPercent;
    if (percent == null) return false;
    if (displayMode == ProviderUsageDisplayMode.lowOnly) {
      return percent >= (warnUsedPercent ?? 80);
    }
    return true;
  }

  bool get isEmpty =>
      windows.isEmpty &&
      accounts.isEmpty &&
      modelShares.isEmpty &&
      onDemand == null &&
      unavailable == null &&
      displayMode == null &&
      precision == null &&
      warnUsedPercent == null &&
      dangerUsedPercent == null &&
      showUnavailable == null &&
      summaryLabel == null;

  /// Null for a missing, malformed or empty `usage`. Never throws.
  static ProviderUsage? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final accounts = <ProviderUsageAccount>[];
    final rawAccounts = raw['accounts'];
    if (rawAccounts is List) {
      for (final item in rawAccounts.take(_maxAccounts)) {
        final account = ProviderUsageAccount.tryParse(item);
        if (account != null) accounts.add(account);
      }
    }
    final shares = <ProviderUsageShare>[];
    final rawShares = raw['model_shares'];
    if (rawShares is List) {
      for (final item in rawShares.take(_maxShares)) {
        final share = ProviderUsageShare.tryParse(item);
        if (share != null) shares.add(share);
      }
    }
    final usage = ProviderUsage(
      windows: _windows(raw['windows']),
      accounts: List.unmodifiable(accounts),
      onDemand: _bool(raw['on_demand']),
      unavailable: _bool(raw['unavailable']),
      modelShares: List.unmodifiable(shares),
      displayMode: switch (raw['display_mode']) {
        'low_only' => ProviderUsageDisplayMode.lowOnly,
        'persistent' => ProviderUsageDisplayMode.persistent,
        _ => null,
      },
      precision: _precision(raw['precision']),
      warnUsedPercent: _percent(raw['warn_used_percent']),
      dangerUsedPercent: _percent(raw['danger_used_percent']),
      showUnavailable: _bool(raw['show_unavailable']),
      summaryLabel: _label(raw['summary_label']),
    );
    return usage.isEmpty ? null : usage;
  }

  static bool? _bool(Object? value) => value is bool ? value : null;

  static int? _precision(Object? value) {
    if (value is! int || value < 0 || value > 3) return null;
    return value;
  }

  static double? _percent(Object? value) {
    if (value is! num || !value.isFinite) return null;
    return value.toDouble().clamp(0, 100).toDouble();
  }

  static String? _label(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.length <= 80 ? trimmed : trimmed.substring(0, 80);
  }

  static List<ProviderUsageWindow> _windows(Object? raw) {
    if (raw is! List) return const [];
    return List.unmodifiable([
      for (final item in raw.take(_maxWindows))
        ?ProviderUsageWindow.tryParse(item),
    ]);
  }
}
