import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';

final ValueNotifier<Locale?> selectedAppLocale = ValueNotifier(null);

class LanguageSwitcher extends StatelessWidget {
  const LanguageSwitcher({super.key});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: context.l10n.text('language'),
      icon: const Icon(Icons.language),
      onSelected: (code) => selectedAppLocale.value = Locale(code),
      itemBuilder: (context) => AppLocalizations.languageNames.entries
          .map(
            (entry) => PopupMenuItem<String>(
              value: entry.key,
              child: Text(entry.value),
            ),
          )
          .toList(),
    );
  }
}
