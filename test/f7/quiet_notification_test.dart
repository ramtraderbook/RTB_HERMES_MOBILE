import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/notifications/notification_delivery_store.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/notifications/quiet_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  sqflite.databaseFactory = databaseFactoryFfi;
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late String deliveryPath;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('quiet-');
    deliveryPath = '${directory.path}/notification_delivery_v1.db';
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls = [];
    SharedPreferences.setMockInitialValues({
      'app_locale': 'en',
      'notif_perm_requested': true,
      'notif_background_listen': true,
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'initialize' || 'areNotificationsEnabled' => true,
        'getNotificationAppLaunchDetails' => {'notificationLaunchedApp': false, 'notificationResponse': null},
        _ => null,
      };
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  Future<Map<String, dynamic>> finish(SharedPreferences prefs, {required bool ok, required String job}) async {
    final service = NotificationService(
      prefs,
      deliveryStore: NotificationDeliveryStore(databaseFactory: databaseFactoryFfi, databasePath: deliveryPath),
    )..appInForeground = false;
    calls.clear();
    await service.cronFinished(
      title: 'daily-report',
      ok: ok,
      connId: 'node',
      sessionId: 'cron_$job',
      executionId: 'exec-$job',
      jobId: job,
      profile: 'Research',
      preview: 'Report ready',
    );
    final shown = calls.where((c) => c.method == 'show').single;
    final args = Map<String, dynamic>.from(shown.arguments as Map);
    return Map<String, dynamic>.from(args['platformSpecifics'] as Map);
  }

  test('a muted bot posts its completion silently but its failure still alerts', () async {
    final prefs = await SharedPreferences.getInstance();
    await QuietPolicy(prefs).setProfileMuted('research', true);
    expect((await finish(prefs, ok: true, job: 'a'))['silent'], isTrue);
    expect((await finish(prefs, ok: false, job: 'b'))['silent'], isFalse);
  });

  test('without silence the completion is not silent', () async {
    final prefs = await SharedPreferences.getInstance();
    expect((await finish(prefs, ok: true, job: 'c'))['silent'], isFalse);
  });

  test('quiet hours silence a finished run but a failed run still alerts', () async {
    final prefs = await SharedPreferences.getInstance();
    await QuietPolicy(prefs).setQuietHours(enabled: true, startMinute: 600, endMinute: 600); // all day
    Future<Map<String, dynamic>> run({required bool ok, required String id}) async {
      final service = NotificationService(
        prefs,
        deliveryStore: NotificationDeliveryStore(databaseFactory: databaseFactoryFfi, databasePath: deliveryPath),
      )..appInForeground = false;
      calls.clear();
      await service.runFinished(title: 'run', ok: ok, connId: 'node', sessionId: 's-$id', runId: id, profile: 'research');
      final shown = calls.where((c) => c.method == 'show').single;
      return Map<String, dynamic>.from((Map<String, dynamic>.from(shown.arguments as Map))['platformSpecifics'] as Map);
    }
    expect((await run(ok: true, id: 'r1'))['silent'], isTrue);
    expect((await run(ok: false, id: 'r2'))['silent'], isFalse);
  });

  test('native rich path: a failed run alerts during quiet hours, a finished one does not', () async {
    const rich = MethodChannel('hermes/rich_notifications');
    final posts = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(rich, (call) async {
      if (call.method == 'postConversation' || call.method == 'postRow') {
        posts.add(Map<Object?, Object?>.from(call.arguments as Map));
        return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(rich, null));
    final prefs = await SharedPreferences.getInstance();
    await QuietPolicy(prefs).setQuietHours(enabled: true, startMinute: 600, endMinute: 600);
    Future<Object?> run({required bool ok, required String id}) async {
      final service = NotificationService(
        prefs,
        deliveryStore: NotificationDeliveryStore(databaseFactory: databaseFactoryFfi, databasePath: deliveryPath),
      )..appInForeground = false;
      posts.clear();
      await service.runFinished(title: 'run', ok: ok, connId: 'node', sessionId: 's-$id', runId: id, profile: 'research');
      expect(posts, hasLength(1), reason: 'posted through the native rich renderer');
      return posts.single['alert'];
    }
    expect(await run(ok: true, id: 'n1'), isFalse);
    expect(await run(ok: false, id: 'n2'), isTrue);
  });
}
