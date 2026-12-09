import 'package:hermes_android/core/design/hicons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../widgets/install_source_section.dart';
import '../widgets/animated_hermes_logo.dart' show kConsoleIconAsset;
import '../design/hermes_design.dart';
import '../feedback/feedback_policy.dart';
import '../branding/rtb_branding.dart';
import 'privacy_policy_screen.dart';

/// Acerca de: identidad de la app, estado del proyecto, atribuciones y
/// acceso a las licencias open source. Las licencias viven aquí a propósito
/// — no son una pantalla protagonista.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key, this.xHandle = rtbXHandle});

  final String xHandle;

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  static const _repositoryUrl =
      'https://github.com/ramtraderbook/RTB_HERMES_MOBILE';
  static bool _appLicensesRegistered = false;

  static const _upstreamMitNotice = '''
hermes-android
https://github.com/rusty4444/hermes-android

The upstream project declares the MIT license in its README.

MIT License

Copyright (c) rusty4444 and hermes-android contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
''';

  String _version = '…';

  Future<void> _openLink(String url) async {
    try {
      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) throw Exception('launchUrl=false');
    } catch (e) {
      debugPrint('[about] no se pudo abrir $url: $e');
      if (!mounted) return;
      AppFeedback.of(
        context,
      ).notify(FeedbackKind.error, Strings.of(context).aboutLinkError);
    }
  }

  @override
  void initState() {
    super.initState();
    if (!_appLicensesRegistered) {
      LicenseRegistry.addLicense(() async* {
        final projectLicense = await rootBundle.loadString('LICENSE');
        yield LicenseEntryWithLineBreaks(const [
          rtbProductName,
        ], projectLicense);
        yield const LicenseEntryWithLineBreaks([
          'hermes-android (upstream)',
        ], _upstreamMitNotice);
        yield LicenseEntryWithLineBreaks(const [
          'Ares',
        ], await rootBundle.loadString('assets/licenses/ares-MIT.txt'));
        yield LicenseEntryWithLineBreaks(
          const ['LobeHub Icons'],
          await rootBundle.loadString('assets/licenses/lobehub-icons-MIT.txt'),
        );
        final fontLicense = await rootBundle.loadString('assets/fonts/OFL.txt');
        yield LicenseEntryWithLineBreaks(const [
          'Inter',
          'Nunito',
          'Montserrat',
          'JetBrains Mono',
        ], fontLicense);
        final iconLicense = await rootBundle.loadString(
          'assets/fonts/MaterialSymbols-LICENSE.txt',
        );
        yield LicenseEntryWithLineBreaks(const [
          'Material Symbols',
        ], iconLicense);
        yield LicenseEntryWithLineBreaks(const [
          'Mermaid',
        ], await rootBundle.loadString('assets/viewers/mermaid-LICENSE.txt'));
        yield LicenseEntryWithLineBreaks(
          const ['model-viewer'],
          await rootBundle.loadString(
            'assets/viewers/model-viewer-LICENSE.txt',
          ),
        );
        yield LicenseEntryWithLineBreaks(const [
          'Draco',
        ], await rootBundle.loadString('assets/viewers/draco-LICENSE.txt'));
        yield LicenseEntryWithLineBreaks(
          const ['Basis Universal'],
          await rootBundle.loadString(
            'assets/viewers/basis-universal-LICENSE.txt',
          ),
        );
      });
      _appLicensesRegistered = true;
    }
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _version = '${info.version}+${info.buildNumber}');
    } catch (e) {
      debugPrint(
        '[about] excepción silenciada (se avisa al usuario y se sigue): $e',
      );
      if (mounted) setState(() => _version = '—');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).hermes;
    final s = Strings.of(context);
    return HermesPage(
      title: s.aboutScreenTitle,
      children: [
        // Identidad
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Row(
            children: [
              Image.asset(
                kConsoleIconAsset,
                key: const Key('about-console-icon'),
                width: 56,
                height: 56,
                // Decodificar acotado al tamaño mostrado (×3 de DPR).
                cacheWidth: 168,
                cacheHeight: 168,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) =>
                    Icon(HIcons.auto_awesome, size: 40, color: colors.accent),
              ),
              const SizedBox(width: HermesSpace.x4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rtbProductName,
                      style: HermesType.display.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    HermesStatusText(label: 'v$_version', meta: ''),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
          child: Text(
            s.rtbCopyright,
            style: HermesType.text.copyWith(color: colors.textSecondary),
          ),
        ),
        HermesSectionHeader(s.aboutSectionLegal),
        HermesListGroup(
          children: [
            HermesListRow(
              icon: HIcons.description_outlined,
              title: s.aboutLicensesTitle,
              subtitle: s.aboutThirdParty,
              onTap: () => showLicensePage(
                context: context,
                applicationName: rtbProductName,
                applicationVersion: 'v$_version',
              ),
            ),
            HermesListRow(
              icon: HIcons.fork_right_outlined,
              title: s.aboutBaseProject,
              subtitle: s.rtbCredits,
              subtitleMaxLines: 6,
            ),
            HermesListRow(
              icon: HIcons.visibility_off_outlined,
              iconColor: colors.success,
              title: s.aboutPrivacyPolicyTitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PrivacyPolicyScreen(),
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const _FullLicenseScreen(),
              ),
            ),
            child: Text(s.rtbLegalNotice),
          ),
        ),
        HermesSectionHeader(s.aboutSectionLinks),
        HermesListGroup(
          children: [
            HermesListRow(
              icon: HIcons.language_outlined,
              title: s.rtbRepository,
              subtitle: _repositoryUrl,
              trailing: Icon(
                HIcons.open_in_new,
                size: 18,
                color: colors.textDisabled,
              ),
              onTap: () => _openLink(_repositoryUrl),
            ),
            if (widget.xHandle.trim().isNotEmpty)
              HermesListRow(
                key: const Key('about-x-link'),
                icon: HIcons.language_outlined,
                title: s.rtbSocialTitle,
                subtitle: '@${widget.xHandle.replaceFirst('@', '')}',
                onTap: () => _openLink(
                  'https://x.com/${widget.xHandle.replaceFirst('@', '')}',
                ),
              ),
          ],
        ),
        // Which channel delivers the updates (it was only in the full list of
        // Settings, which has no row of its own any more).
        const SizedBox(height: HermesSpace.x4),
        const InstallSourceSection(),
        // Nota de compatibilidad
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 16, 6, 0),
          child: Text(
            s.aboutUnofficial,
            style: HermesType.support.copyWith(color: colors.textTertiary),
          ),
        ),
      ],
    );
  }
}

class _FullLicenseScreen extends StatelessWidget {
  const _FullLicenseScreen();

  @override
  Widget build(BuildContext context) => HermesPage(
    title: Strings.of(context).rtbLicenseTitle,
    children: [
      FutureBuilder<String>(
        future: rootBundle.loadString('LICENSE'),
        builder: (context, snapshot) => SelectableText(snapshot.data ?? ''),
      ),
    ],
  );
}
