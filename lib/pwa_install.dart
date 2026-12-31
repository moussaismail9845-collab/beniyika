import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';
import 'pwa_install_stub.dart'
    if (dart.library.js_interop) 'pwa_install_web.dart'
    as platform;

/// Exposes the browser's installation prompt, with manual instructions when
/// the browser does not provide a native prompt (including Safari).
class PwaInstallAction extends StatefulWidget {
  const PwaInstallAction({
    super.key,
    this.enabled = kIsWeb,
    this.showLabel = false,
    this.isInstalled = platform.isPwaInstalled,
    this.requestInstall = platform.requestPwaInstall,
    this.watchInstalled = platform.watchPwaInstalled,
  });

  final bool enabled;
  final bool showLabel;
  final bool Function() isInstalled;
  final Future<String> Function() requestInstall;
  final void Function() Function(void Function()) watchInstalled;

  @override
  State<PwaInstallAction> createState() => _PwaInstallActionState();
}

class _PwaInstallActionState extends State<PwaInstallAction> {
  bool _installed = false;
  bool _busy = false;
  void Function()? _unsubscribe;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      _installed = widget.isInstalled();
      _unsubscribe = widget.watchInstalled(() {
        if (mounted) setState(() => _installed = widget.isInstalled());
      });
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    super.dispose();
  }

  Future<void> _install() async {
    if (_busy || _installed) return;
    setState(() => _busy = true);
    String result;
    try {
      result = await widget.requestInstall();
    } catch (_) {
      result = 'unavailable';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _installed = result == 'installed' || widget.isInstalled();
    });
    if (_installed || result == 'dismissed') return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.l10n.text('pwa_install')),
        content: Text(dialogContext.l10n.text('pwa_manual_install')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(dialogContext.l10n.text('pwa_close')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _installed) return const SizedBox.shrink();
    final icon = _busy
        ? const SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.install_mobile);
    if (widget.showLabel) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: OutlinedButton.icon(
          onPressed: _busy ? null : _install,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          icon: icon,
          label: Text(context.l10n.text('pwa_install_action')),
        ),
      );
    }
    return IconButton(
      tooltip: context.l10n.text('pwa_install'),
      onPressed: _busy ? null : _install,
      icon: icon,
    );
  }
}
