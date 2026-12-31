import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_localizations.dart';

const dashboardNavy = Color(0xFF102A43);
const dashboardGold = Color(0xFFF2B84B);
const dashboardGoldText = Color(0xFF795400);
const dashboardSand = Color(0xFFF5EFE3);
const dashboardGreen = Color(0xFF176534);
const dashboardWaitingBlue = Color(0xFF1D4F91);
const dashboardWashingPurple = Color(0xFF5B2C83);
const dashboardReadyGreen = Color(0xFF176534);
const dashboardDebtRed = Color(0xFFA61B1B);
const dashboardMuted = Color(0xFF475569);
const dashboardBlue = dashboardWaitingBlue;
const dashboardInk = dashboardNavy;

String subscriptionCurrencyCode(String? countryCode) {
  final country = countryCode?.trim().toUpperCase();
  const currencyByCountry = <String, String>{
    'AE': 'AED',
    'AR': 'ARS',
    'AT': 'EUR',
    'AU': 'AUD',
    'BE': 'EUR',
    'BR': 'BRL',
    'CA': 'CAD',
    'CH': 'CHF',
    'CN': 'CNY',
    'CZ': 'CZK',
    'DE': 'EUR',
    'DK': 'DKK',
    'EG': 'EGP',
    'ES': 'EUR',
    'FI': 'EUR',
    'FR': 'EUR',
    'GB': 'GBP',
    'GR': 'EUR',
    'HK': 'HKD',
    'ID': 'IDR',
    'IE': 'EUR',
    'IL': 'ILS',
    'IN': 'INR',
    'IT': 'EUR',
    'JP': 'JPY',
    'KR': 'KRW',
    'KW': 'KWD',
    'MA': 'MAD',
    'MX': 'MXN',
    'MY': 'MYR',
    'NL': 'EUR',
    'NO': 'NOK',
    'NZ': 'NZD',
    'PL': 'PLN',
    'PT': 'EUR',
    'QA': 'QAR',
    'SA': 'SAR',
    'SE': 'SEK',
    'SG': 'SGD',
    'TH': 'THB',
    'TR': 'TRY',
    'US': 'USD',
    'ZA': 'ZAR',
  };
  return currencyByCountry[country] ?? 'USD';
}

DateTime? subscriptionTrialEndsAt(Object? value) {
  if (value is DateTime) return value.toLocal();
  if (value is String) return DateTime.tryParse(value)?.toLocal();
  return null;
}

String ticketServiceLabel(Map<String, dynamic> ticket) {
  final names = ticket['service_names'];
  if (names is List) {
    final cleaned = names
        .map((name) => name?.toString().trim() ?? '')
        .where((name) => name.isNotEmpty)
        .toList();
    if (cleaned.isNotEmpty) return cleaned.join(', ');
  }
  return ticket['service_name']?.toString() ?? '';
}

int? subscriptionDaysRemaining(Object? value, {DateTime? now}) {
  final endsAt = subscriptionTrialEndsAt(value);
  if (endsAt == null) return null;
  final today = now ?? DateTime.now();
  return DateTime(endsAt.year, endsAt.month, endsAt.day)
      .difference(DateTime(today.year, today.month, today.day))
      .inDays;
}

enum SubscriptionPlan { monthly, annual }

class SubscriptionQuote {
  const SubscriptionQuote({
    required this.currencyCode,
    required this.symbol,
  });

  final String currencyCode;
  final String symbol;
}

SubscriptionQuote subscriptionQuoteForCountry(String? countryCode) {
  final country = countryCode?.toUpperCase();
  if (country == 'TR') {
    return const SubscriptionQuote(currencyCode: 'TRY', symbol: '₺');
  }
  if (country == 'GB') {
    return const SubscriptionQuote(currencyCode: 'GBP', symbol: '£');
  }
  const euroCountries = {
    'AT', 'BE', 'CY', 'DE', 'EE', 'ES', 'FI', 'FR', 'GR', 'HR', 'IE',
    'IT', 'LT', 'LU', 'LV', 'MT', 'NL', 'PT', 'SI', 'SK',
  };
  if (euroCountries.contains(country)) {
    return const SubscriptionQuote(currencyCode: 'EUR', symbol: '€');
  }
  return const SubscriptionQuote(currencyCode: 'USD', symbol: '\$');
}

const subscriptionTrialDays = 7;
const subscriptionPreExpiryAlertDays = 3;

DateTime? subscriptionTrialExpiry(Object? createdAt) {
  final created = dateTime(createdAt);
  return created?.add(const Duration(days: subscriptionTrialDays));
}

bool shouldShowSubscriptionExpiryAlert(Object? expiresAt, {DateTime? now}) {
  final remaining = subscriptionDaysRemaining(expiresAt, now: now);
  return remaining != null &&
      remaining >= 0 &&
      remaining <= subscriptionPreExpiryAlertDays;
}

/// Columns fetched for each wash row in the admin dashboard list.
const adminWashSelectColumns =
    'id,name,city,phone,logo_url,is_open,subscription_status,subscription_plan,'
    'trial_ends_at';

/// Columns fetched for each wash row in the customer browse/search list.
const customerWashSelectColumns =
    'id,name,address,city,phone,logo_url,is_open,is_busy,rating,rating_count,'
    'loyalty_offer,loyalty_target,latitude,longitude';

/// Columns fetched for the single wash loaded by the owner dashboard.
const ownerWashSelectColumns =
    'id,name,address,city,phone,owner_id,logo_url,latitude,longitude,is_open,'
    'is_busy,staff_perms,subscription_plan,subscription_status,trial_ends_at,'
    'loyalty_offer,loyalty_target,custom_debt_msg,custom_ready_msg';

/// Decodes the authorized dashboard RPC response, retaining exactly the
/// documented dashboard columns. No direct wash-table read is needed.
Map<String, dynamic>? ownerWashDashboardRow(Object? response) {
  if (response is! List) {
    throw StateError('Invalid wash dashboard response.');
  }
  if (response.isEmpty) return null;
  if (response.length != 1 || response.single is! Map) {
    throw StateError('Expected a single wash dashboard.');
  }
  final row = Map<String, dynamic>.from(response.single as Map);
  return {
    for (final column in ownerWashSelectColumns.split(',')) column: row[column],
  };
}

/// Returns the human-readable subscription plan label. Only [monthly] and
/// [annual] are accepted; a trial or unknown/missing plan reads as "not set".
String subscriptionPlanLabel(
  AppLocalizations l10n,
  Object? status,
  Object? plan,
) {
  final normalized = plan?.toString().trim();
  final valid = normalized == 'monthly' || normalized == 'annual';
  if (status?.toString() == 'trial' || !valid) {
    return l10n.text('plan_not_set');
  }
  return l10n.text(normalized!);
}

/// Builds the update payload for switching a wash's subscription status.
Map<String, dynamic> subscriptionChangesForStatus(String status, {DateTime? now}) {
  switch (status) {
    case 'active':
      return {'subscription_status': 'active', 'is_active': true};
    case 'expired':
      return {'subscription_status': 'expired', 'is_active': false};
    case 'trial':
      final base = (now ?? DateTime.now()).toUtc();
      return {
        'subscription_status': 'trial',
        'is_active': true,
        'trial_ends_at': base
            .add(const Duration(days: subscriptionTrialDays))
            .toIso8601String(),
      };
    default:
      throw ArgumentError.value(status, 'status', 'Unknown subscription status');
  }
}

/// Runs [update], routing any error to [onError]. Returns true on success.
Future<bool> guardWashUpdate(
  Future<void> Function() update, {
  required void Function(Object error) onError,
}) async {
  try {
    await update();
    return true;
  } catch (error) {
    onError(error);
    return false;
  }
}

const carBrandSuggestions = <String>[
  'Acura',
  'Alfa Romeo',
  'Aston Martin',
  'Audi',
  'Bentley',
  'BMW',
  'BYD',
  'Cadillac',
  'Chery',
  'Chevrolet',
  'Chrysler',
  'Citroën',
  'Cupra',
  'Dacia',
  'Daewoo',
  'Daihatsu',
  'Dodge',
  'DS Automobiles',
  'Ferrari',
  'Fiat',
  'Ford',
  'Geely',
  'Genesis',
  'GMC',
  'Honda',
  'Hummer',
  'Hyundai',
  'Infiniti',
  'Isuzu',
  'Iveco',
  'Jaguar',
  'Jeep',
  'Kia',
  'Koenigsegg',
  'Lamborghini',
  'Lancia',
  'Land Rover',
  'Lexus',
  'Lincoln',
  'Lotus',
  'Lucid',
  'Maserati',
  'Mazda',
  'McLaren',
  'Mercedes-Benz',
  'MG',
  'MINI',
  'Mitsubishi',
  'Nissan',
  'Opel',
  'Peugeot',
  'Polestar',
  'Porsche',
  'Renault',
  'Rivian',
  'Rolls-Royce',
  'Saab',
  'SEAT',
  'Škoda',
  'Smart',
  'Subaru',
  'Suzuki',
  'Tesla',
  'Togg',
  'Tofaş',
  'Toyota',
  'Volkswagen',
  'Volvo',
];

Iterable<String> carBrandOptions(String input) {
  final prefix = input.trim().toLowerCase();
  if (prefix.isEmpty) return const <String>[];
  return carBrandSuggestions.where(
    (brand) => brand.toLowerCase().startsWith(prefix),
  );
}

const _carModelsByBrand = <String, List<String>>{
  'Audi': ['A3', 'A4', 'A6', 'Q3', 'Q5', 'Q7'],
  'BMW': ['1 Series', '3 Series', '5 Series', 'X1', 'X3', 'X5'],
  'Ford': ['Focus', 'Fiesta', 'Kuga', 'Mondeo', 'Ranger'],
  'Honda': ['Civic', 'Accord', 'CR-V', 'HR-V'],
  'Hyundai': ['i20', 'i30', 'Tucson', 'Santa Fe'],
  'Kia': ['Ceed', 'Sportage', 'Sorento', 'Rio'],
  'Mercedes-Benz': ['A-Class', 'C-Class', 'E-Class', 'GLA', 'GLC'],
  'Nissan': ['Qashqai', 'Juke', 'X-Trail', 'Micra'],
  'Renault': ['Clio', 'Megane', 'Captur', 'Austral'],
  'Toyota': ['Corolla', 'Yaris', 'Camry', 'RAV4', 'Hilux'],
  'Volkswagen': ['Golf', 'Polo', 'Passat', 'Tiguan', 'T-Roc'],
};

Iterable<String> carBrandModelOptions(String input) {
  final query = input.trim().toLowerCase();
  if (query.isEmpty) return const <String>[];
  final separator = query.indexOf(' ');
  if (separator > 0) {
    final brandQuery = query.substring(0, separator);
    final modelQuery = query.substring(separator + 1).trim();
    final entry = _carModelsByBrand.entries.where(
      (entry) => entry.key.toLowerCase().startsWith(brandQuery),
    );
    return entry.expand(
      (entry) => entry.value
          .where((model) => model.toLowerCase().contains(modelQuery))
          .map((model) => '${entry.key} $model'),
    );
  }
  return carBrandOptions(input);
}

Color ticketStatusColor(String status) => switch (status.toLowerCase()) {
  'booked' || 'waiting' => dashboardWaitingBlue,
  'washing' => dashboardWashingPurple,
  'ready' || 'at_wash' || 'delivered' => dashboardReadyGreen,
  'picking_up' || 'returning' => dashboardBlue,
  'cancelled' => dashboardDebtRed,
  _ => dashboardNavy,
};

class WashDoodleBackground extends StatelessWidget {
  const WashDoodleBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: const _WashDoodlePainter(),
    child: SizedBox.expand(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: child,
      ),
    ),
  );
}

class _WashDoodlePainter extends CustomPainter {
  const _WashDoodlePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = dashboardSand);
    final navyLine = Paint()
      ..color = const Color(0x1B102A43)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final goldLine = Paint()
      ..color = const Color(0x1FF2B84B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var index = 0, y = 24.0; y < size.height; index++, y += 92) {
      _drawEdgeDoodles(canvas, 0, y, index, navyLine, goldLine);
      _drawEdgeDoodles(
        canvas,
        size.width - 7,
        y + 38,
        index + 1,
        goldLine,
        navyLine,
      );
    }
  }

  void _drawEdgeDoodles(
    Canvas canvas,
    double x,
    double y,
    int index,
    Paint first,
    Paint second,
  ) {
    canvas.drawCircle(Offset(x + 3, y + 3), 2, first);
    canvas.drawCircle(Offset(x + 6, y + 8), 1.3, second);
    final drop = Path()
      ..moveTo(x + 3.5, y + 14)
      ..quadraticBezierTo(x + 0.5, y + 18, x + 3.5, y + 20)
      ..quadraticBezierTo(x + 6.5, y + 18, x + 3.5, y + 14);
    canvas.drawPath(drop, first);

    final carY = y + 27;
    final car = Path()
      ..moveTo(x + 0.5, carY + 4)
      ..lineTo(x + 1, carY + 1.8)
      ..lineTo(x + 2.5, carY + 0.5)
      ..lineTo(x + 5, carY + 0.5)
      ..lineTo(x + 6.5, carY + 2)
      ..lineTo(x + 7, carY + 4)
      ..close();
    canvas.drawPath(car, index.isEven ? second : first);
    canvas.drawCircle(Offset(x + 2, carY + 4), .8, first);
    canvas.drawCircle(Offset(x + 5.5, carY + 4), .8, first);
  }

  @override
  bool shouldRepaint(_WashDoodlePainter oldDelegate) => false;
}

double asDouble(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

String money(Object? amount, {String currency = '₺'}) =>
    '$currency${asDouble(amount).toStringAsFixed(2)}';

String? publicStorageObjectPath(String? url, String bucket) {
  final uri = Uri.tryParse(url ?? '');
  if (uri == null || uri.host.isEmpty) return null;
  final segments = uri.pathSegments;
  for (var index = 2; index + 3 < segments.length; index++) {
    if (segments[index - 2] == 'storage' &&
        segments[index - 1] == 'v1' &&
        segments[index] == 'object' &&
        segments[index + 1] == 'public' &&
        segments[index + 2] == bucket) {
      return segments.skip(index + 3).join('/');
    }
  }
  return null;
}

Future<List<Map<String, dynamic>>> fetchAllPages(
  Future<List<Map<String, dynamic>>> Function(int start, int end) fetchPage, {
  int pageSize = 500,
}) async {
  if (pageSize < 1) throw ArgumentError.value(pageSize, 'pageSize');
  final rows = <Map<String, dynamic>>[];
  for (var start = 0; ; start += pageSize) {
    final page = await fetchPage(start, start + pageSize - 1);
    rows.addAll(page);
    if (page.length < pageSize) return rows;
  }
}

String digitalInvoiceMessage(
  AppLocalizations l10n, {
  required String washName,
  required String customerName,
  required String plate,
  required String serviceName,
  required String paymentMethod,
  required String date,
  required String total,
}) {
  final payment = switch (paymentMethod) {
    'cash' => l10n.text('invoice_payment_cash'),
    'card' => l10n.text('invoice_payment_card'),
    'debt' => l10n.text('invoice_payment_debt'),
    'free_loyalty' => l10n.text('invoice_payment_loyalty'),
    _ => paymentMethod,
  };
  return l10n
      .text('invoice_message_template')
      .replaceAll('{wash}', washName)
      .replaceAll(
        '{customer}',
        customerName.trim().isEmpty ? l10n.text('customer') : customerName,
      )
      .replaceAll('{plate}', plate)
      .replaceAll(
        '{service}',
        serviceName.trim().isEmpty ? l10n.text('wash_service') : serviceName,
      )
      .replaceAll('{payment}', payment)
      .replaceAll('{date}', date)
      .replaceAll('{total}', total);
}

String paymentMethodLabel(AppLocalizations l10n, Object? method) =>
    switch (method) {
      'cash' => l10n.text('payment_cash'),
      'card' => l10n.text('payment_card'),
      'debt' => l10n.text('payment_debt'),
      _ =>
        method?.toString().trim().isNotEmpty == true ? method.toString() : '—',
    };
double pickupTotalPrice(
  double servicePrice,
  double pickupDeliveryFee, {
  required bool pickupRequested,
}) => servicePrice + (pickupRequested ? pickupDeliveryFee : 0);

double maxPickupDeliveryFee(
  Iterable<Map<String, dynamic>> services,
  Set<String> selectedNames,
) {
  var maxFee = 0.0;
  for (final row in services) {
    if (!selectedNames.contains(row['name']?.toString())) continue;
    final fee = asDouble(row['pickup_delivery_fee']);
    if (fee > maxFee) maxFee = fee;
  }
  return maxFee;
}

double priceAfterDiscount(Object? price, Object? discountPercent) {
  return asDouble(price);
}

String percentageText(Object? value) {
  final percent = asDouble(value);
  if (percent == percent.roundToDouble()) return percent.toInt().toString();
  return percent
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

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

class ChangePasswordAction extends StatelessWidget {
  const ChangePasswordAction({super.key, required this.client});

  final SupabaseClient client;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: context.l10n.text('change_password'),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (context) => _ChangePasswordDialog(client: client),
    ),
    icon: const Icon(Icons.lock_outline),
  );
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog({required this.client});

  final SupabaseClient client;

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _updatePassword() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      await widget.client.auth
          .updateUser(UserAttributes(password: _password.text))
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.text('password_updated'))),
      );
    } catch (error) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.text('change_password')),
    content: Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _password,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            decoration: InputDecoration(
              labelText: context.l10n.text('new_password'),
            ),
            validator: (value) => value == null || value.length < 6
                ? context.l10n.text('password_short')
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _confirmation,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            decoration: InputDecoration(
              labelText: context.l10n.text('confirm_new_password'),
            ),
            validator: (value) => value != _password.text
                ? context.l10n.text('password_mismatch')
                : null,
            onFieldSubmitted: (_) => _updatePassword(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.of(context).pop(),
        child: Text(context.l10n.text('cancel')),
      ),
      FilledButton(
        onPressed: _saving ? null : _updatePassword,
        child: _saving
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(context.l10n.text('update_password')),
      ),
    ],
  );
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
        color: Colors.white,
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
