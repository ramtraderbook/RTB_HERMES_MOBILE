import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/attachment_card.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

import 'support/remove_test_dir.dart';

void main() {
  testWidgets('gallery receives a fresh dated copy for image and video', (tester) async {
    final directory = Directory.systemTemp.createTempSync('gallery-date-');
    addTearDown(() => removeTestDir(directory));
    final source = File('${directory.path}/old.png');
    source.writeAsBytesSync([1, 2, 3]);
    source.setLastModifiedSync(DateTime(2001));
    final paths = <String>[];
    var fail = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('gal'), (call) async {
      if (call.method == 'requestPermission') return true;
      final path = (call.arguments as Map)['path'] as String;
      final copy = File(path);
      paths.add(path);
      expect(path, isNot(source.path));
      expect(await copy.readAsBytes(), [1, 2, 3]);
      expect((await copy.lastModified()).year, DateTime.now().year);
      if (fail) throw PlatformException(code: 'save_failed');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('gal'), null));
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: const Scaffold(body: Text('context')),
    ));
    final context = tester.element(find.text('context'));
    await tester.runAsync(() async {
      await saveMediaToGallery(context, source);
      await saveMediaToGallery(context, source, isVideo: true);
      fail = true;
      await saveMediaToGallery(context, source);
    });
    expect(paths.length, 3);
    for (final path in paths) {
      expect(File(path).existsSync(), isFalse);
    }
    expect(source.lastModifiedSync().year, 2001);
  });
}
