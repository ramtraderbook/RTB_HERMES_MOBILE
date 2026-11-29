import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:hermes_android/core/screens/profile_editor_screen.dart';
import 'package:hermes_android/core/services/profile_pet_service.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/core/companion/data/companion_import_service.dart';
import 'package:hermes_android/core/companion/data/companion_repository.dart';
import 'package:hermes_android/core/services/profile_pet_visual_adapter.dart';
import 'package:hermes_android/core/models/profile_pet.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/bot_visual_identity.dart';
import 'package:hermes_android/core/services/bot_identity_mutation_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';

import 'support/rpc_frame_helpers.dart';

class _Dashboard extends DashboardClient {
  _Dashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');
  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'test');
}

class _Assets implements HermesDesktopProfileAssetsGateway {
  final calls = <String>[];
  bool failClear = false;
  @override
  Future<AgentProfileAvatar?> profileAvatar(String profileName) async => null;
  @override
  Future<void> clearProfileAvatar(String profile) async {
    if (failClear) throw StateError('restore failed');
  }

  @override
  Future<void> setProfileAvatar({
    required String profile,
    required String dataUri,
  }) async {
    calls.add('avatar');
  }

  @override
  Future<void> saveProfileBotMeta({
    required String profile,
    String? title,
    String? shape,
    String? colorHex,
    bool? hidden,
    bool? pinned,
    BotVisualIdentity? identity,
  }) async {
    calls.add('meta');
  }
}

class _Pets implements HermesDesktopPetGateway {
  bool failSelect = false;
  bool enabled = false;
  @override
  Stream<TuiGatewayEvent> get events => const Stream.empty();
  @override
  Future<ProfilePetInfo> profilePetInfo({
    String profile = '',
    String? knownRevision,
  }) async => enabled
      ? const ProfilePetInfo(enabled: true, slug: 'nullmouth')
      : ProfilePetInfo.disabled;
  @override
  Future<ProfilePetGallery> profilePetGallery({
    String profile = '',
    bool localOnly = false,
  }) async => const ProfilePetGallery(
    enabled: false,
    active: '',
    pets: [
      ProfilePetGalleryEntry(
        slug: 'nullmouth',
        displayName: 'Nullmouth',
        installed: true,
      ),
    ],
  );
  @override
  Future<String?> profilePetThumb({
    String profile = '',
    required String slug,
    String url = '',
  }) async => null;
  @override
  Future<ProfilePetSelection> profilePetSelect({
    String profile = '',
    required String slug,
  }) async {
    if (failSelect) {
      throw const TuiGatewayRpcError('pet.select', 'pet is not installed');
    }
    enabled = true;
    return ProfilePetSelection(slug: slug);
  }

  @override
  Future<bool> profilePetDisable({String profile = ''}) async {
    enabled = false;
    return true;
  }
}

class _FailVisual implements ProfilePetVisualMaterializer {
  @override
  Future<ProfilePetVisual> materialize(
    ProfilePetInfo info, {
    required String connectionId,
    required String profileId,
  }) async => throw const FormatException('invalid atlas');
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  for (final kind in ['selection', 'materialization', 'uncertain']) {
    testWidgets('editor shows $kind failure', (tester) async {
      tester.view.physicalSize = const Size(1000, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final assets = _Assets()..failClear = kind == 'uncertain';
      final pets = _Pets()..failSelect = kind != 'materialization';
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: Strings.localizationsDelegates,
          supportedLocales: Strings.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfileEditorScreen(
                      connection: SavedConnection(
                        id: 'test',
                        label: 'test',
                        host: '127.0.0.1',
                        port: 8642,
                        apiKey: 'test',
                        dashboardUrl: 'http://127.0.0.1:1',
                      ),
                      profile: const AgentProfile(name: 'test'),
                      gateway: assets,
                      petService: ProfilePetService(pets),
                      petVisualMaterializer: _FailVisual(),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await _frames(tester);
      await tester.tap(find.byKey(const ValueKey('profile-editor-avatar')));
      await _frames(tester);
      final mode = find.byKey(const ValueKey('profile-editor-mode-pet'));
      await tester.ensureVisible(mode);
      await tester.pump();
      await tester.tap(mode);
      await _frames(tester);
      final done = find.byKey(const ValueKey('profile-editor-sheet-done'));
      if (done.evaluate().isNotEmpty) {
        await tester.ensureVisible(done);
        await tester.pump();
        await tester.tap(done);
        await _frames(tester);
      }
      await tester.tap(find.byKey(const ValueKey('profile-editor-save')));
      await _frames(tester);
      final message = kind == 'materialization'
          ? 'No se pudo preparar el avatar de la mascota'
          : 'No se pudo activar la mascota';
      expect(find.text(message), findsOneWidget);
      // Server-provided text is never shown, only the localized step.
      expect(find.textContaining('invalid atlas'), findsNothing);
      expect(find.textContaining('pet is not installed'), findsNothing);
      if (kind == 'uncertain') {
        expect(
          find.byKey(const ValueKey('profile-editor-uncertain')),
          findsOneWidget,
        );
      }
    });
  }
  test('selection reasons suppress sensitive addresses and tokens', () async {
    for (final message in [
      'refused https://example.invalid/path',
      'token=private',
      'credential abc',
      '0123456789abcdefghijklmn',
    ]) {
      final service = BotIdentityMutationService(
        assets: _Assets(),
        readPet: (_) async => ProfilePetInfo.disabled,
        selectPet: (_, _) async =>
            throw TuiGatewayRpcError('pet.select', message),
        disablePet: (_) async => true,
        materializeSelectedPet: (_, _) async => throw StateError('unexpected'),
      );
      final result = await service.apply(
        profile: const AgentProfile(name: 'test'),
        target: const PetSpriteIdentity(slug: 'nullmouth'),
        previousPet: ProfilePetInfo.disabled,
        previousAvatar: null,
      );
      expect(result.reason, 'Operation failed');
    }
    final service = BotIdentityMutationService(
      assets: _Assets(),
      readPet: (_) async => ProfilePetInfo.disabled,
      selectPet: (_, _) async => throw TuiGatewayRpcError(
        'pet.select',
        List.filled(50, 'error').join(' '),
      ),
      disablePet: (_) async => true,
      materializeSelectedPet: (_, _) async => throw StateError('unexpected'),
    );
    final result = await service.apply(
      profile: const AgentProfile(name: 'test'),
      target: const PetSpriteIdentity(slug: 'nullmouth'),
      previousPet: ProfilePetInfo.disabled,
      previousAvatar: null,
    );
    expect(result.reason!.length, 120);
  });
  test('selection refusal reports its step and reason', () async {
    final service = BotIdentityMutationService(
      assets: _Assets(),
      readPet: (_) async => ProfilePetInfo.disabled,
      selectPet: (_, _) async =>
          throw const TuiGatewayRpcError('pet.select', 'pet is not installed'),
      disablePet: (_) async => true,
      materializeSelectedPet: (_, _) async => throw StateError('unexpected'),
    );
    final dynamic result = await service.apply(
      profile: const AgentProfile(name: 'test'),
      target: const PetSpriteIdentity(slug: 'nullmouth'),
      previousPet: ProfilePetInfo.disabled,
      previousAvatar: null,
    );
    expect(result.step.toString(), contains('petSelection'));
    expect(result.reason, 'pet is not installed');
    expect(result.status, BotIdentityMutationStatus.rolledBack);
  });
  test('installed Hermes pet info and selection contract', () async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffcc0000), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(1536, 2288);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    final png = bytes!.buffer.asUint8List();
    final padded = Uint8List(2848636)..setAll(0, png);
    final payload = <String, dynamic>{
      'enabled': true,
      'slug': 'nullmouth',
      'displayName': 'Nullmouth',
      'mime': 'image/png',
      'spritesheetBase64': base64Encode(padded),
      'spritesheetRevision': 'sha256:test',
      'frameW': 192,
      'frameH': 208,
      'framesPerState': 6,
      'framesByState': {'idle': 6},
      'framesByRow': {'0': 6},
      'loopMs': 1100,
      'scale': 0.33,
      'stateRows': [
        'idle',
        'running-right',
        'running-left',
        'waving',
        'jumping',
        'failed',
        'waiting',
        'running',
        'review',
      ],
    };
    final parsed = ProfilePetInfo.fromJson(payload);
    expect(parsed.enabled, isTrue);
    expect(parsed.slug, 'nullmouth');
    final dir = await Directory.systemTemp.createTemp('pet-contract-');
    addTearDown(() => dir.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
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
        final result = frame['method'] == 'pet.info'
            ? payload
            : {'ok': true, 'slug': 'nullmouth', 'displayName': 'Nullmouth'};
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      }
    });
    final client = TuiGatewayClient(
      SavedConnection(
        id: 'test',
        label: 'test',
        host: '127.0.0.1',
        port: 8642,
        apiKey: 'test',
        dashboardUrl: 'http://127.0.0.1:${server.port}',
      ),
      dashboard: _Dashboard(),
    );
    addTearDown(client.close);
    expect((await client.profilePetInfo(profile: 'test')).slug, 'nullmouth');
    expect(
      (await client.profilePetSelect(profile: 'test', slug: 'nullmouth')).slug,
      'nullmouth',
    );
    final companion = await const CompanionImportService()
        .materializeProfilePet(parsed, storageRoot: dir);
    expect(companion.slug, 'nullmouth');
    expect(companion.isValid, isTrue);
    final invalidPayload = {
      ...payload,
      'stateRows': List.generate(12, (index) => 'row$index'),
    };
    await expectLater(
      const CompanionImportService().materializeProfilePet(
        ProfilePetInfo.fromJson(invalidPayload),
        storageRoot: dir,
      ),
      throwsA(isA<CompanionImportException>()),
    );
    final assets = _Assets();
    final adapter = ProfilePetVisualAdapter(
      repository: CompanionRepository(importedRootProvider: () async => dir),
    );
    final service = BotIdentityMutationService(
      assets: assets,
      readPet: (profile) => client.profilePetInfo(profile: profile),
      selectPet: (profile, slug) async {
        await client.profilePetSelect(profile: profile, slug: slug);
        return true;
      },
      disablePet: (_) async => true,
      materializeSelectedPet: (profile, info) async {
        final visual = await adapter.materialize(
          info,
          connectionId: 'test',
          profileId: profile,
        );
        expect(visual.avatar.width, 192);
        expect(visual.avatar.height, 208);
        expect(
          visual.avatar.bytes.length,
          lessThan(AgentProfileAvatar.maxBytes),
        );
        return visual;
      },
    );
    final result = await service.apply(
      profile: const AgentProfile(name: 'test'),
      target: const PetSpriteIdentity(slug: 'nullmouth'),
      previousPet: ProfilePetInfo.disabled,
      previousAvatar: null,
    );
    expect(result.status, BotIdentityMutationStatus.applied);
    expect(assets.calls, ['avatar', 'meta']);
  });
}
