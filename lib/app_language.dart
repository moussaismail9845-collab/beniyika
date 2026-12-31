import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';

import 'package:shared_preferences/shared_preferences.dart';

final selectedTheme = ValueNotifier<ThemeMode>(ThemeMode.system);

Future<void> restoreTheme() async {
  try {
    final saved = (await SharedPreferences.getInstance()).getString(
      'oto.theme',
    );
    selectedTheme.value =
        ThemeMode.values.where((m) => m.name == saved).firstOrNull ??
        ThemeMode.system;
  } catch (_) {
    /* Storage may be disabled by the browser. */
  }
}

/// A separate route keeps the previous sheet visible and dims only the
/// layers below this menu. Back and outside taps dismiss one level.
Future<T?> showChoicePanel<T extends Object>(
  BuildContext context, {
  required String title,
  required T current,
  required Map<T, String> choices,
}) => showGeneralDialog<T>(
  context: context,
  barrierDismissible: true,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  barrierColor: Theme.of(context).dialogTheme.barrierColor ?? Colors.black54,
  transitionDuration: MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 235),
  transitionBuilder: (context, animation, secondary, child) {
    final eased = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return FadeTransition(
      opacity: eased,
      child: SlideTransition(
        position: eased.drive(
          Tween<Offset>(begin: const Offset(0, .045), end: Offset.zero),
        ),
        child: ScaleTransition(
          alignment: Alignment.bottomCenter,
          scale: eased.drive(Tween<double>(begin: .96, end: 1)),
          child: child,
        ),
      ),
    );
  },
  pageBuilder: (dialog, animation, secondary) {
    final colors = Theme.of(dialog).colorScheme;
    return SafeArea(
      child: Dialog(
        key: const ValueKey('choice-panel'),
        alignment: Alignment.bottomCenter,
        insetPadding: const EdgeInsets.fromLTRB(14, 24, 14, 16),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 420,
            maxHeight: MediaQuery.sizeOf(dialog).height * .72,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              ListTile(
                title: Text(
                  title,
                  style: Theme.of(dialog).textTheme.titleMedium,
                ),
                subtitle: Text(choices[current] ?? ''),
                trailing: IconButton(
                  tooltip: MaterialLocalizations.of(dialog).closeButtonLabel,
                  onPressed: () => Navigator.pop(dialog),
                  icon: const Icon(Icons.keyboard_arrow_down),
                ),
              ),
              Divider(
                height: 1,
                indent: 18,
                endIndent: 18,
                color: colors.outline.withValues(alpha: .45),
              ),
              const SizedBox(height: 6),
              for (final entry in choices.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    selectedTileColor: colors.primary.withValues(alpha: .11),
                    selected: entry.key == current,
                    selectedColor: colors.primary,
                    title: Text(entry.value),
                    trailing: entry.key == current
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => Navigator.pop(dialog, entry.key),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  },
);

class ThemePicker extends StatelessWidget {
  const ThemePicker({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: selectedTheme,
    builder: (context, mode, _) {
      final title = context.l10n.text('theme_mode');
      final choices = {
        for (final v in ThemeMode.values)
          v: context.l10n.text('${v.name}_mode'),
      };
      return ListTile(
        leading: const Icon(Icons.palette_outlined),
        title: Text(title),
        subtitle: Text(choices[mode]!),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final value = await showChoicePanel(
            context,
            title: title,
            current: mode,
            choices: choices,
          );
          if (value == null || !context.mounted || value == mode) return;
          selectedTheme.value = value;
          try {
            await (await SharedPreferences.getInstance()).setString(
              'oto.theme',
              value.name,
            );
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(content: Text(context.l10n.text('operation_error'))),
              );
            }
          }
        },
      );
    },
  );
}

final ValueNotifier<Locale?> selectedAppLocale = ValueNotifier(null);

class LanguageSwitcher extends StatelessWidget {
  const LanguageSwitcher({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: context.l10n.text('language'),
    icon: const Icon(Icons.language),
    onPressed: () async {
      final code = await showChoicePanel(
        context,
        title: context.l10n.text('language'),
        current: Localizations.localeOf(context).languageCode,
        choices: AppLocalizations.languageNames,
      );
      if (context.mounted && code != null) {
        selectedAppLocale.value = Locale(code);
      }
    },
  );
}
