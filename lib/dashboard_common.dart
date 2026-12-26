import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_localizations.dart';

const dashboardBlue = Color(0xFF0066FF);
const dashboardInk = Color(0xFF173B3A);

String normalizePlate(String value) =>
    value.toUpperCase().replaceAll(RegExp(r'\s+'), '');

class PlateNumberTextInputFormatter extends TextInputFormatter {
  const PlateNumberTextInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = normalizePlate(newValue.text);
    int normalizedOffset(int offset) {
      final boundedOffset = offset.clamp(0, newValue.text.length);
      return normalizePlate(newValue.text.substring(0, boundedOffset)).length;
    }

    return newValue.copyWith(
      text: text,
      selection: TextSelection(
        baseOffset: normalizedOffset(newValue.selection.baseOffset),
        extentOffset: normalizedOffset(newValue.selection.extentOffset),
        affinity: newValue.selection.affinity,
        isDirectional: newValue.selection.isDirectional,
      ),
    );
  }
}

double asDouble(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

String money(Object? amount, {String currency = '₺'}) =>
    '$currency${asDouble(amount).toStringAsFixed(2)}';

DateTime? dateTime(Object? value) {
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value)?.toLocal();
  return null;
}

String elapsedLabel(
  Object? startedAt, {
  DateTime? now,
  required String minuteUnit,
}) {
  final started = dateTime(startedAt);
  if (started == null) return '—';
  final minutes = (now ?? DateTime.now()).difference(started).inMinutes;
  return '${minutes < 0 ? 0 : minutes} $minuteUnit';
}

String shortDate(Object? value) {
  final date = dateTime(value);
  if (date == null) return '—';
  final local = date.toLocal();
  return '${local.day.toString().padLeft(2, '0')}.'
      '${local.month.toString().padLeft(2, '0')}.${local.year} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

Future<void> launchExternal(
  BuildContext context,
  Uri uri, {
  LaunchMode mode = LaunchMode.platformDefault,
}) async {
  try {
    if (!await launchUrl(uri, mode: mode)) {
      throw StateError('Could not open ${uri.scheme} link.');
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }
}

Future<void> launchWhatsApp(
  BuildContext context,
  String phone,
  String message,
) async {
  final normalizedPhone = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (normalizedPhone.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.text('valid_phone_required'))),
    );
    return;
  }
  final uri = Uri.https('wa.me', normalizedPhone.replaceAll('+', ''), {
    'text': message,
  });
  await launchExternal(context, uri, mode: LaunchMode.externalApplication);
}

class WashLogo extends StatelessWidget {
  const WashLogo({super.key, required this.url, this.size = 64});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final imageUrl = url?.trim() ?? '';
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .24),
      child: Container(
        width: size,
        height: size,
        color: const Color(0xFFEAF1FF),
        alignment: Alignment.center,
        child: imageUrl.isEmpty
            ? Icon(
                Icons.local_car_wash_outlined,
                color: dashboardBlue,
                size: size * .5,
              )
            : Image.network(
                imageUrl,
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => Icon(
                  Icons.local_car_wash_outlined,
                  color: dashboardBlue,
                  size: size * .5,
                ),
              ),
      ),
    );
  }
}

class BouncingClockWidget extends StatefulWidget {
  const BouncingClockWidget({super.key});

  @override
  State<BouncingClockWidget> createState() => _BouncingClockWidgetState();
}

class _BouncingClockWidgetState extends State<BouncingClockWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
    lowerBound: 0,
    upperBound: 1,
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, -3 * _controller.value),
        child: child,
      ),
      child: const Icon(
        Icons.access_time_rounded,
        size: 17,
        color: dashboardBlue,
      ),
    );
  }
}

class SoapBubblesOverlay extends StatefulWidget {
  const SoapBubblesOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<SoapBubblesOverlay> createState() => _SoapBubblesOverlayState();
}

class _SoapBubblesOverlayState extends State<SoapBubblesOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => CustomPaint(
        painter: _SoapBubblesPainter(_controller.value),
        child: child,
      ),
      child: widget.child,
    );
  }
}

class _SoapBubblesPainter extends CustomPainter {
  const _SoapBubblesPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final glow = Paint()..color = const Color(0x1233CBE8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)),
      glow,
    );
    final bubblePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x5538BDE0);
    for (var index = 0; index < 5; index++) {
      final phase = (progress + index / 5) % 1;
      final x = size.width * ((index * 0.23 + 0.12) % 1);
      final y = size.height * (1 - phase);
      canvas.drawCircle(Offset(x, y), 2.4 + (index % 3), bubblePaint);
    }
  }

  @override
  bool shouldRepaint(_SoapBubblesPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
