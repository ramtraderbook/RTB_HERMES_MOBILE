import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../design/hermes_design.dart';
import '../widgets/compact_markdown.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) => HermesPage(
    title: Strings.of(context).aboutPrivacyPolicyTitle,
    children: [
      FutureBuilder<String>(
        future: rootBundle.loadString('assets/legal/privacy_rtb.md'),
        builder: (context, snapshot) {
          if (snapshot.hasError) return Text(Strings.of(context).rtbPrivacyLoadError);
          if (!snapshot.hasData) return const CircularProgressIndicator();
          return CompactMarkdown(data: snapshot.data!, tone: CompactMarkdownTone.body);
        },
      ),
    ],
  );
}
