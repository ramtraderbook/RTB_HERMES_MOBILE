import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/chat/chat_markdown_body.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

Widget host(String data) => MaterialApp(
  localizationsDelegates: Strings.localizationsDelegates,
  supportedLocales: Strings.supportedLocales,
  locale: const Locale('es'),
  theme: AppTheme.hermesRedDark,
  home: Scaffold(
    body: SingleChildScrollView(
      child: SizedBox(width: 360, child: ChatMarkdownBody(data: data)),
    ),
  ),
);

void main() {
  testWidgets('HTML is not rendered as a live platform view', (tester) async {
    await tester.pumpWidget(host('<script>alert(1)</script>\n\n<iframe src=x>'));
    expect(find.byType(HtmlElementView), findsNothing);
    expect(find.byWidgetPredicate((w) => w.runtimeType.toString().contains('WebView')), findsNothing);
  });

  testWidgets('javascript link does not launch', (tester) async {
    var calls = 0;
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return false;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(host('[unsafe](javascript:alert(1))'));
    final link = find.textContaining('unsafe');
    expect(link, findsOneWidget);
    await tester.tap(link);
    await tester.pump();
    expect(calls, 0);
  });

  testWidgets('file and data image sources are not loaded', (tester) async {
    await tester.pumpWidget(host('![](file:///etc/image.png)'));
    expect(find.byType(Image), findsNothing);
    expect(find.byKey(const ValueKey('chat-gated-image-failed')), findsOneWidget);
    expect(find.text(Strings.of(tester.element(find.byType(ChatGatedImage))).chatImageTapToEnlarge), findsOneWidget);
  });

  testWidgets('code copy preserves exact text', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    const code = 'print("café")\n\tprint(2)';
    await tester.pumpWidget(host('```python\n$code\n```'));
    final copy = find.byKey(const ValueKey('chat-code-copy'));
    expect(copy, findsOneWidget);
    await tester.tap(copy);
    await tester.pump();
    expect(copied, code);
  });

  testWidgets('Spanish and Unicode render intact', (tester) async {
    const text = 'Ñandú, acción, café ☕ 🚀';
    await tester.pumpWidget(host(text));
    expect(find.textContaining(text), findsOneWidget);
  });
}
