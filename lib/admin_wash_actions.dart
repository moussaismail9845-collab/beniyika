import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';

enum AdminWashAction { archive, restore, delete }

String adminWashResultKey(String result) => switch (result) {
  'archived' => 'wash_archived',
  'restored' => 'wash_restored',
  'deleted' => 'wash_deleted',
  'related_records' => 'wash_related_records',
  'changed' || 'not_found' => 'wash_changed',
  _ => 'wash_action_failed',
};

String adminWashErrorKey(String? code) =>
    code == '42501' ? 'wash_action_forbidden' : 'wash_action_failed';

/// The caller supplies only an administrator-authorized management endpoint.
/// Confirmation must name the selected wash; no action runs when dismissed.
class AdminWashActions extends StatelessWidget {
  const AdminWashActions({
    super.key,
    required this.washName,
    required this.active,
    required this.busy,
    required this.onAction,
  });

  final String washName;
  final bool active;
  final bool busy;
  final Future<void> Function(AdminWashAction) onAction;

  Future<void> _confirm(BuildContext context, AdminWashAction action) async {
    final name = action.name;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final l10n = dialogContext.l10n;
        return AlertDialog(
          title: Text(l10n.text('wash_${name}_action')),
          content: Text(
            l10n.text('wash_${name}_confirm').replaceAll('{name}', washName),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.text('wash_action_cancel')),
            ),
            FilledButton(
              style: action == AdminWashAction.delete
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(dialogContext)
                          .colorScheme
                          .error,
                      foregroundColor: Theme.of(dialogContext)
                          .colorScheme
                          .onError,
                    )
                  : null,
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.text('wash_${name}_action')),
            ),
          ],
        );
      },
    );
    if (confirmed == true && context.mounted) await onAction(action);
  }

  @override
  Widget build(BuildContext context) {
    final action = active ? AdminWashAction.archive : AdminWashAction.restore;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 4,
      children: [
        TextButton.icon(
          onPressed: busy ? null : () => _confirm(context, action),
          icon: Icon(
            active ? Icons.archive_outlined : Icons.unarchive_outlined,
          ),
          label: Text(context.l10n.text('wash_${action.name}_action')),
        ),
        TextButton.icon(
          onPressed: busy
              ? null
              : () => _confirm(context, AdminWashAction.delete),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          icon: const Icon(Icons.delete_outline),
          label: Text(context.l10n.text('wash_delete_action')),
        ),
      ],
    );
  }
}
