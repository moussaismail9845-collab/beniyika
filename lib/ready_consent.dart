import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'owner_offline_localizations.dart';

/// Shown only for a provisioned wash. Consent applies to this visit and number.
class ReadyConsent extends StatefulWidget {
  const ReadyConsent({super.key, required this.client, required this.ticket});
  final SupabaseClient client;
  final Map<String, dynamic> ticket;
  @override
  State<ReadyConsent> createState() => _ConsentState();
}

class _ConsentState extends State<ReadyConsent> {
  String? state;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    load(null);
  }

  Future<void> load(bool? allow) async {
    setState(() => busy = true);
    try {
      final result = await widget.client
          .rpc(
            'ready_consent',
            params: {
              'p_ticket': widget.ticket['id'],
              'p_phone': widget.ticket['customer_phone'],
              'p_allow': allow,
            },
          )
          .retry(enabled: false)
          .timeout(const Duration(seconds: 8));
      if (mounted) setState(() => state = result as String);
    } catch (_) {
      if (mounted && allow != null) {
        setState(() => state = 'unknown');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.offlineText('offline_save_failed')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (state == 'unknown') {
      return TextButton(
        onPressed: busy ? null : () => load(null),
        child: Text(context.l10n.text('retry')),
      );
    }
    if (state != 'on' && state != 'off') return const SizedBox.shrink();
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      value: state == 'on',
      title: Text(context.l10n.offlineText('wa_consent')),
      subtitle: Text(
        widget.ticket['customer_phone'].toString(),
        textDirection: TextDirection.ltr,
      ),
      onChanged: busy ? null : load,
    );
  }
}
