import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hermes_android/core/models/provider_usage.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/session_model_sheet.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/l10n/app_localizations_es.dart';

import 'support/rpc_frame_helpers.dart';

Map<String, dynamic> _usageJson({double used = 42.5, Map<String, Object?>? extra}) => {
  'windows': [
    {'label': 'Weekly', 'used_percent': used},
  ],
  ...?extra,
};

ModelProvider _provider({
  String slug = 'codex',
  String name = 'Codex',
  List<String> models = const ['m-a', 'm-b'],
  ProviderUsage? usage,
}) => ModelProvider(
  slug: slug,
  name: name,
  isCurrent: true,
  authenticated: true,
  authType: '',
  oauthProviderId: '',
  keyEnv: '',
  warning: '',
  models: models,
  usage: usage,
);

Future<void> _pumpSheet(
  WidgetTester tester,
  List<ModelProvider> providers, {
  bool openAll = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.fromId('amber'),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SessionModelSheetBody(
            key: UniqueKey(),
            providers: providers,
            isSelected: (slug, id) => slug == providers.first.slug && id == 'm-a',
            isSelectedProvider: (slug) => slug == providers.first.slug,
            cardInfo: (_, _) => const SessionModelCardInfo(),
            modelLabel: (id) => id,
            onPick: (_, _) {},
            reasoning: null,
            reasoningSupported: true,
            onReasoning: (_) {},
            fastMode: null,
            fastSupported: true,
            onFastMode: (_) {},
          ),
        ),
      ),
    ),
  );
  if (openAll) {
    await tester.tap(find.byKey(const ValueKey('model-all-link')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

class _TicketDashboardClient extends DashboardClient {
  _TicketDashboardClient()
    : super(host: '127.0.0.1', port: 1, manualToken: 'unused');

  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'usage');
}

void main() {
  group('ProviderUsage 1.0.4 fields', () {
    test('parses the additive picker usage policy and shares', () {
      final usage = ProviderUsage.tryParse({
        'windows': [
          {'label': 'Weekly', 'used_percent': 42.5},
        ],
        'on_demand': true,
        'unavailable': false,
        'model_shares': [
          {'model_id': 'm-a', 'percent': 70},
          {'model_id': 'm-b', 'percent': 30},
          {'model_id': '', 'percent': 10},
          {'model_id': 'bad', 'percent': 'x'},
        ],
        'display_mode': 'low_only',
        'precision': 1,
        'warn_used_percent': 60,
        'danger_used_percent': 90,
        'show_unavailable': true,
        'summary_label': ' Weekly limit ',
      })!;

      expect(usage.onDemand, isTrue);
      expect(usage.unavailable, isFalse);
      expect(usage.displayMode, ProviderUsageDisplayMode.lowOnly);
      expect(usage.precision, 1);
      expect(usage.warnUsedPercent, 60);
      expect(usage.dangerUsedPercent, 90);
      expect(usage.showUnavailable, isTrue);
      expect(usage.summaryLabel, 'Weekly limit');
      expect(usage.modelShares.map((s) => (s.modelId, s.percent)), [
        ('m-a', 70.0),
        ('m-b', 30.0),
      ]);
    });

    test('an unavailable row with no windows is still a usage object', () {
      final usage = ProviderUsage.tryParse({
        'unavailable': true,
        'show_unavailable': true,
        'on_demand': true,
        'summary_label': 'Usage',
      })!;
      expect(usage.unavailable, isTrue);
      expect(usage.showUnavailable, isTrue);
      expect(usage.onDemand, isTrue);
      expect(usage.summaryLabel, 'Usage');
      expect(usage.windows, isEmpty);
    });

    test('shares alone survive and clamp their percent', () {
      final usage = ProviderUsage.tryParse({
        'model_shares': [
          {'model_id': 'm-a', 'percent': 140},
          {'model_id': 'm-b', 'percent': -5},
        ],
      })!;
      expect(usage.modelShares.map((s) => s.percent), [100.0, 0.0]);
    });

    test('malformed additive fields are ignored', () {
      final usage = ProviderUsage.tryParse({
        'windows': [
          {'label': 'Weekly', 'used_percent': 10},
        ],
        'display_mode': 'sometimes',
        'precision': -2,
        'warn_used_percent': 'high',
        'danger_used_percent': double.infinity,
        'show_unavailable': 'yes',
        'summary_label': '   ',
        'unavailable': 'no',
        'on_demand': 1,
        'model_shares': 'many',
      })!;
      expect(usage.displayMode, isNull);
      expect(usage.precision, isNull);
      expect(usage.warnUsedPercent, isNull);
      expect(usage.dangerUsedPercent, isNull);
      expect(usage.showUnavailable, isNull);
      expect(usage.summaryLabel, isNull);
      expect(usage.unavailable, isNull);
      expect(usage.onDemand, isNull);
      expect(usage.modelShares, isEmpty);
    });

    test('a row with only new fields is not treated as empty', () {
      expect(
        ProviderUsage.tryParse({'summary_label': 'Weekly'}),
        isNotNull,
      );
      expect(ProviderUsage.tryParse({'windows': <Object>[]}), isNull);
    });
  });

  group('mergeProviderUsageRows', () {
    test('replaces usage by slug, id or alias and keeps catalog models', () {
      final catalog = [
        _provider(slug: 'codex', models: const ['m-a', 'm-b']),
        _provider(slug: 'custom:local', name: 'Local', models: const ['l-a']),
      ];
      final merged = mergeProviderUsageRows(catalog, [
        ModelProvider.fromJson({
          'slug': 'CODEX',
          'usage': _usageJson(used: 71, extra: {'summary_label': 'Weekly'}),
        }),
        ModelProvider.fromJson({
          'provider': 'local',
          'usage': _usageJson(used: 12, extra: {'on_demand': true}),
        }),
        ModelProvider.fromJson({
          'id': 'missing',
          'usage': _usageJson(used: 99),
        }),
      ]);

      expect(merged, hasLength(2));
      expect(merged.first.models, ['m-a', 'm-b']);
      expect(merged.first.usage!.summaryLabel, 'Weekly');
      expect(merged.first.usage!.usedPercent, 71);
      expect(merged.last.slug, 'custom:local');
      expect(merged.last.usage!.usedPercent, 12);
      expect(merged.last.models, ['l-a']);
    });

    test('ignores rows without usage and preserves providers untouched', () {
      final catalog = [_provider()];
      final merged = mergeProviderUsageRows(catalog, [
        ModelProvider.fromJson({'slug': 'codex'}),
      ]);
      expect(merged.single.usage, isNull);
    });
  });

  group('clients', () {
    test('REST getModelOptions sends picker_usage=true and parses usage', () async {
      final requests = <Uri>[];
      final client = DashboardClient(
        host: 'hermes.local',
        useHttps: true,
        port: 9119,
        httpClientOverride: MockClient((request) async {
          if (request.url.path == '/') {
            return http.Response(
              '<script>window.__HERMES_SESSION_TOKEN__="test-token";</script>',
              200,
            );
          }
          if (request.url.path == '/api/model/options') {
            requests.add(request.url);
            return http.Response(
              jsonEncode({
                'providers': [
                  {
                    'slug': 'codex',
                    'usage': _usageJson(
                      extra: {
                        'on_demand': true,
                        'display_mode': 'persistent',
                        'summary_label': 'Weekly',
                        'model_shares': [
                          {'model_id': 'm-a', 'percent': 64},
                        ],
                      },
                    ),
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        }),
      );
      addTearDown(client.close);

      final rows = await client.getModelOptions(pickerUsage: true);
      expect(requests.single.queryParameters['picker_usage'], 'true');
      expect(rows.single.slug, 'codex');
      expect(rows.single.usage!.onDemand, isTrue);
      expect(rows.single.usage!.summaryLabel, 'Weekly');
      expect(rows.single.usage!.modelShares.single.modelId, 'm-a');

      await client.getModelOptions();
      expect(
        requests.last.queryParameters.containsKey('picker_usage'),
        isFalse,
        reason: 'a normal catalog read must not ask for picker usage',
      );
    });

    test('gateway pickerUsage sends model.options with picker_usage true', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final frames = <Map<String, dynamic>>[];
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'event',
            'params': {'type': 'gateway.ready', 'payload': <String, dynamic>{}},
          }),
        );
        await for (final raw in socket) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          if (isClientCapabilitiesFrame(frame)) {
            socket.add(jsonEncode(clientCapabilitiesResponse(frame)));
            continue;
          }
          frames.add(frame);
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'result': {
                'providers': [
                  {
                    'slug': 'codex',
                    'usage': _usageJson(
                      used: 33,
                      extra: {
                        'on_demand': true,
                        'summary_label': 'Weekly',
                      },
                    ),
                  },
                ],
              },
            }),
          );
        }
      });
      final client = TuiGatewayClient(
        SavedConnection(
          id: 'picker-usage',
          label: 'Usage',
          host: '127.0.0.1',
          port: 8642,
          apiKey: 'key',
          dashboardUrl: 'http://127.0.0.1:${server.port}',
        ),
        dashboard: _TicketDashboardClient(),
      );
      addTearDown(client.close);

      final rows = await client.pickerUsage(profile: 'work');
      expect(rows.single.slug, 'codex');
      expect(rows.single.usage!.summaryLabel, 'Weekly');
      expect(rows.single.usage!.usedPercent, 33);
      expect(frames.single['method'], 'model.options');
      final params = frames.single['params'] as Map<String, dynamic>;
      expect(params['picker_usage'], isTrue);
      expect(params['profile'], 'work');
      expect(params.containsKey('refresh'), isFalse);
    });
  });

  group('model sheet usage', () {
    final strings = StringsEs();

    testWidgets('persistent usage shows summary, percent and TalkBack label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final usage = ProviderUsage.tryParse(
        _usageJson(
          used: 42.5,
          extra: {
            'display_mode': 'persistent',
            'precision': 1,
            'summary_label': 'Weekly',
            'warn_used_percent': 70,
            'danger_used_percent': 90,
          },
        ),
      )!;
      await _pumpSheet(tester, [_provider(usage: usage)]);

      final indicator = find.byKey(const ValueKey('model-provider-usage-codex'));
      expect(indicator, findsOneWidget);
      expect(
        find.descendant(
          of: indicator,
          matching: find.text(
            strings.mdlPillUsageSummary(
              'Weekly',
              strings.mdlPillUsagePercent('42.5'),
            ),
          ),
        ),
        findsOneWidget,
      );
      final semantics = tester.getSemantics(indicator);
      expect(
        semantics.label,
        contains(strings.mdlPillUsageUsed('42.5')),
      );
      expect(semantics.label, contains('Weekly'));
      handle.dispose();
    });

    testWidgets('warn and danger thresholds colour the bar', (tester) async {
      Color? barColor(WidgetTester tester, String slug) => tester
          .widget<LinearProgressIndicator>(
            find.byKey(ValueKey('model-provider-usage-bar-$slug')),
          )
          .color;

      final colors = AppTheme.fromId('amber').hermes;
      await _pumpSheet(tester, [
        _provider(
          slug: 'ok',
          usage: ProviderUsage.tryParse(
            _usageJson(
              used: 20,
              extra: {'warn_used_percent': 70, 'danger_used_percent': 90},
            ),
          ),
        ),
        _provider(
          slug: 'warn',
          usage: ProviderUsage.tryParse(
            _usageJson(
              used: 75,
              extra: {'warn_used_percent': 70, 'danger_used_percent': 90},
            ),
          ),
        ),
        _provider(
          slug: 'danger',
          usage: ProviderUsage.tryParse(
            _usageJson(
              used: 95,
              extra: {'warn_used_percent': 70, 'danger_used_percent': 90},
            ),
          ),
        ),
      ]);

      expect(barColor(tester, 'ok'), colors.success);
      expect(barColor(tester, 'warn'), colors.warning);
      expect(barColor(tester, 'danger'), colors.error);
    });

    testWidgets('low_only hides usage below the warn threshold', (
      tester,
    ) async {
      Future<void> pumpAt(double used) => _pumpSheet(tester, [
        _provider(
          usage: ProviderUsage.tryParse(
            _usageJson(
              used: used,
              extra: {
                'display_mode': 'low_only',
                'warn_used_percent': 70,
                'summary_label': 'Weekly',
              },
            ),
          ),
        ),
      ]);

      await pumpAt(20);
      expect(find.byKey(const ValueKey('model-provider-usage-codex')), findsNothing);
      await pumpAt(70);
      expect(find.byKey(const ValueKey('model-provider-usage-codex')), findsOneWidget);
      await pumpAt(95);
      expect(find.byKey(const ValueKey('model-provider-usage-codex')), findsOneWidget);
    });

    testWidgets('show_unavailable decides whether an unavailable row appears', (
      tester,
    ) async {
      await _pumpSheet(tester, [
        _provider(
          slug: 'hidden',
          usage: ProviderUsage.tryParse({
            'unavailable': true,
            'on_demand': true,
            'summary_label': 'Weekly',
          }),
        ),
        _provider(
          slug: 'shown',
          usage: ProviderUsage.tryParse({
            'unavailable': true,
            'show_unavailable': true,
            'on_demand': true,
            'summary_label': 'Weekly',
          }),
        ),
      ]);
      expect(find.byKey(const ValueKey('model-provider-usage-hidden')), findsNothing);
      final shown = find.byKey(const ValueKey('model-provider-usage-shown'));
      expect(shown, findsOneWidget);
      expect(
        find.descendant(
          of: shown,
          matching: find.text(strings.mdlPillUsageUnavailable),
        ),
        findsOneWidget,
      );
    });

    testWidgets('model_shares add a small share hint on model rows', (
      tester,
    ) async {
      final usage = ProviderUsage.tryParse(
        _usageJson(
          used: 50,
          extra: {
            'summary_label': 'Weekly',
            'model_shares': [
              {'model_id': 'm-a', 'percent': 70},
            ],
          },
        ),
      );
      await _pumpSheet(tester, [_provider(usage: usage)]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('model-card-codex-m-a')),
          matching: find.text(strings.mdlPillUsageShare('70')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('model-card-codex-m-b')),
          matching: find.text(strings.mdlPillUsageShare('70')),
        ),
        findsNothing,
      );
    });

    testWidgets('legacy usage without 1.0.4 display fields is unchanged', (
      tester,
    ) async {
      final legacy = ProviderUsage.tryParse({
        'windows': [
          {'label': 'Weekly', 'used_percent': 91},
        ],
      });
      await _pumpSheet(tester, [_provider(usage: legacy)]);
      expect(find.byKey(const ValueKey('model-provider-usage-codex')), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('merged picker_usage rows show even without extra metadata', (
      tester,
    ) async {
      final merged = mergeProviderUsageRows([
        _provider(),
      ], [
        ModelProvider.fromJson({'slug': 'codex', 'usage': _usageJson(used: 25)}),
      ]);
      await _pumpSheet(tester, merged);
      expect(
        find.byKey(const ValueKey('model-provider-usage-codex')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('model-provider-usage-codex')),
          matching: find.text(strings.mdlPillUsagePercent('25')),
        ),
        findsOneWidget,
      );
    });
  });
}
