import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/design/glass_strip.dart';
import 'package:hermes_android/core/screens/look_feel_screen.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/theme/box_fill.dart';
import 'package:hermes_android/core/theme/glass_look.dart';
import 'package:hermes_android/core/theme/hermes_tokens.dart';
import 'package:hermes_android/core/theme/look_feel.dart';
import 'package:hermes_android/core/theme/soft_tokens.dart';
import 'package:hermes_android/core/theme/system_color.dart';
import 'package:hermes_android/core/theme/theme_contrast.dart';
import 'package:hermes_android/core/widgets/frosted_backdrop.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _black = Color(0xFF000000);

Future<SharedPreferences> _stored(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

void main() {
  test('AMOLED uses pure black surfaces and outlined elevation', () async {
    final prefs = await _stored({LookFeelPrefs.darkBackgroundKey: 'amoled'});
    final theme = LookFeel.themeData(LookFeelPrefs.read(prefs), Brightness.dark);
    final colors = theme.hermes;
    final chrome = HermesChrome.of(colors);
    final boxes = HermesBoxFill.of(colors);
    final scheme = theme.colorScheme;
    expect(theme.brightness, Brightness.dark);
    expect([
      theme.scaffoldBackgroundColor,
      colors.background,
      colors.surface,
      colors.surfaceVariant,
      scheme.surface,
      scheme.surfaceBright,
      scheme.surfaceContainerLowest,
      scheme.surfaceContainerLow,
      scheme.surfaceContainer,
      scheme.surfaceContainerHigh,
      scheme.surfaceContainerHighest,
      HermesSurfaces.group(colors),
      boxes.group,
      boxes.card,
      boxes.glow,
      chrome.fill,
      chrome.opaque,
      chrome.raised,
      HermesGel.of(colors).glassFill,
      SoftPalette.of(colors, Brightness.dark).surface,
      theme.cardTheme.color,
      theme.bottomSheetTheme.backgroundColor,
      theme.dialogTheme.backgroundColor,
      theme.popupMenuTheme.color,
    ], everyElement(_black));
    expect(GlassMaterial.resolve(colors, GlassLevel.full), isNull);
    expect(theme.colorScheme.surfaceTint, Colors.transparent);
    final outline = ThemeContrast.composite(chrome.line, _black);
    expect(ThemeContrast.ratio(outline, _black), greaterThanOrEqualTo(3));
    for (final shape in [
      theme.cardTheme.shape,
      theme.bottomSheetTheme.shape,
    ]) {
      final side = (shape! as OutlinedBorder).side;
      expect(side.style, BorderStyle.solid);
      expect(side.width, greaterThan(0));
      expect(
        ThemeContrast.ratio(ThemeContrast.composite(side.color, _black), _black),
        greaterThanOrEqualTo(3),
      );
    }
  });

  test('AMOLED keeps RTB Indigo and reaches AA on black', () async {
    final prefs = await _stored({
      LookFeelPrefs.darkBackgroundKey: 'amoled',
      LookFeelPrefs.accentKey: 'orange',
      SystemColorPrefs.key: true,
    });
    final theme = LookFeel.themeData(LookFeelPrefs.read(prefs), Brightness.dark);
    final indigo = AppTheme.fromId('rtb_indigo').hermes;
    final colors = theme.hermes;
    expect(colors.accent, indigo.accent);
    expect(colors.accentHover, indigo.accentHover);
    expect(colors.accentText, indigo.accentText);
    expect(colors.secondary, indigo.secondary);
    for (final ink in [
      colors.textPrimary,
      colors.textSecondary,
      colors.textTertiary,
      colors.accent,
      colors.accentText,
    ]) {
      expect(ThemeContrast.ratio(ink, _black), greaterThanOrEqualTo(4.5));
    }
    expect(
      ThemeContrast.ratio(colors.onAccent, colors.accent),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      ThemeContrast.ratio(theme.iconTheme.color!, _black),
      greaterThanOrEqualTo(3),
    );
    final system = SystemColorPrefs(
      prefs,
      palette: AppTheme.fromId('console').colorScheme,
    );
    addTearDown(system.dispose);
    expect(system.apply(theme), same(theme));
  });

  test('the near-black choice and catalog theme keep layered surfaces', () {
    const nearBlack = LookFeelSettings(
      darkBackground: LookDarkBackground.black,
      accentId: 'indigo',
    );
    final legacy = LookFeel.themeData(nearBlack, Brightness.dark);
    expect(legacy.scaffoldBackgroundColor, const Color(0xFF020202));
    expect(legacy.colorScheme.surface, const Color(0xFF0E0E0E));
    expect(legacy.hermes.accent, LookFeel.accentById('indigo').seed);
    expect(GlassMaterial.resolve(legacy.hermes, GlassLevel.full), isNotNull);
    final indigo = AppTheme.fromId('rtb_indigo');
    expect(indigo.scaffoldBackgroundColor, const Color(0xFF191F2C));
    expect(indigo.colorScheme.surface, const Color(0xFF212635));
    expect(HermesChrome.of(indigo.hermes).opaque, isNot(_black));
  });

  testWidgets('AMOLED stays opaque when the device allows frosting', (
    tester,
  ) async {
    final blurAllowed = FrostedBackdropPolicy.blurAllowed;
    final reduced = FrostedBackdropPolicy.reducedPerformance;
    final ceiling = FrostedBackdropPolicy.effectCeiling;
    final saved = (blurAllowed.value, reduced.value, ceiling.value);
    addTearDown(() {
      blurAllowed.value = saved.$1;
      reduced.value = saved.$2;
      ceiling.value = saved.$3;
    });
    blurAllowed.value = true;
    reduced.value = false;
    ceiling.value = HermesGlassTier.glass;

    Future<(Color, HermesGlass?)> paint(LookDarkBackground background) async {
      late Color fill;
      HermesGlass? strip;
      await tester.pumpWidget(MaterialApp(
        theme: LookFeel.themeData(
          LookFeelSettings(darkBackground: background),
          Brightness.dark,
        ),
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: Column(
            children: [
              FrostedBackdrop(
                sigma: FrostedBackdrop.glassSigma,
                tint: AppTheme.amoledColors.accent.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(HermesRadius.control),
                builder: (context, color) {
                  fill = color;
                  return const SizedBox.square(dimension: HermesSize.tap);
                },
              ),
              HermesGlassStrip(
                child: Builder(builder: (context) {
                  strip = HermesGlassStrip.of(context);
                  return const SizedBox.square(dimension: HermesSize.tap);
                }),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
      return (fill, strip);
    }

    bool legacyFilterEnabled() => tester
        .widgetList<BackdropFilter>(find.byType(BackdropFilter))
        .any((filter) => filter.enabled);

    final amoled = await paint(LookDarkBackground.amoled);
    expect(amoled, (_black, null));
    expect(legacyFilterEnabled(), isFalse);
    expect(FrostedBackdrop.glassVeil(AppTheme.amoledColors), _black);

    final nearBlack = await paint(LookDarkBackground.black);
    expect(nearBlack.$1.a, 0.4);
    expect(nearBlack.$2, isNotNull);
    expect(legacyFilterEnabled(), isTrue);
    blurAllowed.value = false;
    expect((await paint(LookDarkBackground.black)).$2, isNull);
    expect(legacyFilterEnabled(), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the localized choice persists and follows system brightness', (tester) async {
    final shared = await _stored({LookFeelPrefs.sourceKey: 'derived'});
    final prefs = LookFeelPrefs(shared);
    addTearDown(prefs.dispose);
    final platform = tester.binding.platformDispatcher;
    platform.platformBrightnessTestValue = Brightness.dark;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        final themes = LookFeel.materialThemes(prefs.settings);
        return MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: Strings.localizationsDelegates,
          supportedLocales: Strings.supportedLocales,
          theme: themes.theme,
          darkTheme: themes.darkTheme,
          themeAnimationDuration: Duration.zero,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: LookFeelScreen(prefsForTesting: prefs),
        );
      },
    ));
    await tester.pumpAndSettle();
    final choice = find.text('AMOLED (negro puro)');
    final screen = find.byType(LookFeelScreen);
    ThemeData current() => Theme.of(tester.element(screen));
    final before = current().scaffoldBackgroundColor;
    expect(before, isNot(_black));
    expect(choice, findsOneWidget);
    expect(find.byKey(const ValueKey('lfl-dark-black')), findsOneWidget);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(current().scaffoldBackgroundColor, _black);
    await shared.reload();
    final restored = LookFeelPrefs.read(shared);
    expect(restored.darkBackground.name, 'amoled');
    expect(restored.appearance, LookAppearance.system);
    expect(
      LookFeel.materialThemes(restored).darkTheme!.scaffoldBackgroundColor,
      _black,
    );
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(choice, findsNothing);
    expect(current().brightness, Brightness.light);
    final lightBefore = LookFeel.themeData(
      const LookFeelSettings(),
      Brightness.light,
    );
    expect(current().scaffoldBackgroundColor, lightBefore.scaffoldBackgroundColor);
    expect(current().colorScheme, lightBefore.colorScheme);
    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(current().scaffoldBackgroundColor, _black);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
