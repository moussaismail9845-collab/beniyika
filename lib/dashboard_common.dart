import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_localizations.dart';
import 'app_language.dart';

// Dark, layered surfaces follow the draws/coupons app's visual hierarchy.
// Cyan remains OtoWashio's brand accent; gold marks the principal action.
// Stage colors are deliberately independent from the visual brand palette.
const dashboardNavy = Color(0xFF122138);
const dashboardSand = Color(0xFF080F20);
const dashboardGlow = Color(0xFF243858);
const dashboardPanel = Color(0xFF132237);
const dashboardPanelRaised = Color(0xFF203955);
const dashboardOutline = Color(0xFF40546D);
const dashboardControlOutline = Color(0xFF7188A4);
const dashboardText = Color(0xFFF1F5F9);
const dashboardMuted = Color(0xFFC0D0E4);
const dashboardBlue = Color(0xFF7DD3FC);
const dashboardGold = Color(0xFFF5CB74);
const dashboardGoldText = dashboardGold;
const dashboardDanger = Color(0xFFFCA5A5);
const dashboardSuccess = Color(0xFF86EFAC);
const dashboardGreen = Color(0xFF176534);
const dashboardWaitingBlue = Color(0xFF1D4F91);
const dashboardWashingPurple = Color(0xFF1D4ED8);
const dashboardWaitingAmber = Color(0xFF9A4A0A);
const dashboardReadyGreen = Color(0xFF176534);
const dashboardDebtRed = Color(0xFFA61B1B);
const dashboardInk = dashboardText;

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
    'loyalty_offer,loyalty_target,latitude,longitude,working_hours,slot_minutes';

const ownerScheduleSelectColumns = 'working_hours,slot_minutes,slot_capacity';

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
      return {'subscription_status': 'active'};
    case 'expired':
      return {'subscription_status': 'expired'};
    case 'trial':
      final base = (now ?? DateTime.now()).toUtc();
      return {
        'subscription_status': 'trial',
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

// Compact offline catalog. Names remain editable for uncommon and newer models.
const carModelsByBrand = <String, List<String>>{
  'Alfa Romeo': ['Giulia', 'Giulietta', 'Stelvio', 'Tonale'],
  'Audi': ['A1', 'A3', 'A4', 'A5', 'A6', 'A7', 'A8', 'Q2', 'Q3', 'Q5', 'Q7', 'Q8'],
  'BMW': ['1 Series', '2 Series', '3 Series', '4 Series', '5 Series', '7 Series', 'X1', 'X2', 'X3', 'X4', 'X5', 'X6', 'X7', 'i4', 'iX'],
  'BYD': ['Atto 3', 'Dolphin', 'Han', 'Seal', 'Seal U', 'Tang'],
  'Chery': ['Omoda 5', 'Tiggo 4', 'Tiggo 7', 'Tiggo 8'],
  'Chevrolet': ['Aveo', 'Cruze', 'Captiva', 'Malibu', 'Spark', 'Silverado'],
  'Citroën': ['C3', 'C4', 'C5 Aircross', 'Berlingo', 'C-Elysée'],
  'Dacia': ['Duster', 'Jogger', 'Logan', 'Sandero', 'Spring'],
  'Fiat': ['500', 'Doblo', 'Egea', 'Fiorino', 'Linea', 'Panda', 'Punto', 'Tipo'],
  'Ford': ['Focus', 'Fiesta', 'Kuga', 'Mondeo', 'Puma', 'Ranger', 'Transit', 'Tourneo'],
  'Honda': ['Civic', 'Accord', 'CR-V', 'HR-V', 'Jazz', 'City'],
  'Hyundai': ['Accent', 'i10', 'i20', 'i30', 'Elantra', 'Kona', 'Tucson', 'Santa Fe', 'Bayon', 'Ioniq 5'],
  'Isuzu': ['D-Max', 'MU-X'],
  'Jeep': ['Avenger', 'Compass', 'Renegade', 'Wrangler', 'Grand Cherokee'],
  'Kia': ['Ceed', 'Cerato', 'Sportage', 'Sorento', 'Rio', 'Picanto', 'Stonic', 'EV6', 'Niro'],
  'Land Rover': ['Defender', 'Discovery', 'Range Rover', 'Range Rover Evoque', 'Range Rover Sport'],
  'Lexus': ['ES', 'IS', 'NX', 'RX', 'UX'],
  'Mazda': ['2', '3', '6', 'CX-3', 'CX-5', 'CX-30', 'BT-50'],
  'Mercedes-Benz': ['A-Class', 'B-Class', 'C-Class', 'E-Class', 'S-Class', 'CLA', 'GLA', 'GLB', 'GLC', 'GLE', 'Vito', 'Sprinter'],
  'MG': ['3', '4', 'ZS', 'HS', 'Marvel R'],
  'MINI': ['Cooper', 'Countryman', 'Clubman'],
  'Mitsubishi': ['ASX', 'Colt', 'L200', 'Outlander', 'Pajero', 'Space Star'],
  'Nissan': ['Qashqai', 'Juke', 'X-Trail', 'Micra', 'Navara', 'Leaf', 'Ariya', 'Sunny'],
  'Opel': ['Astra', 'Corsa', 'Crossland', 'Grandland', 'Insignia', 'Mokka', 'Combo'],
  'Peugeot': ['208', '308', '301', '508', '2008', '3008', '5008', 'Partner', 'Rifter'],
  'Porsche': ['911', 'Cayenne', 'Macan', 'Panamera', 'Taycan'],
  'Renault': ['Clio', 'Megane', 'Captur', 'Austral', 'Fluence', 'Symbol', 'Taliant', 'Kangoo', 'Scenic', 'Kadjar'],
  'SEAT': ['Arona', 'Ateca', 'Ibiza', 'Leon', 'Tarraco'],
  'Škoda': ['Fabia', 'Kamiq', 'Karoq', 'Kodiaq', 'Octavia', 'Scala', 'Superb'],
  'Subaru': ['Forester', 'Impreza', 'Outback', 'XV', 'Crosstrek'],
  'Suzuki': ['Swift', 'Vitara', 'S-Cross', 'Jimny'],
  'Tesla': ['Model 3', 'Model Y', 'Model S', 'Model X', 'Cybertruck'],
  'Togg': ['T10X', 'T10F'],
  'Tofaş': ['Doğan', 'Kartal', 'Şahin'],
  'Toyota': ['Corolla', 'Yaris', 'Camry', 'RAV4', 'Hilux', 'C-HR', 'Proace', 'Land Cruiser', 'Auris', 'Yaris Cross'],
  'Volkswagen': ['Golf', 'Polo', 'Passat', 'Tiguan', 'T-Roc', 'T-Cross', 'Caddy', 'Transporter', 'Amarok', 'ID.4', 'Touran', 'Jetta'],
  'Volvo': ['S60', 'S90', 'V40', 'V60', 'XC40', 'XC60', 'XC90', 'EX30'],
};

String vehicleSearchKey(String value) => value.toLowerCase()
    .replaceAll('ı', 'i').replaceAll('i̇', 'i')
    .replaceAll('ş', 's').replaceAll('ç', 'c')
    .replaceAll('ğ', 'g').replaceAll('ü', 'u')
    .replaceAll('ö', 'o').replaceAll('š', 's')
    .replaceAll('ë', 'e').replaceAll('é', 'e')
    .replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]'), '');

Iterable<String> carBrandModelOptions(String input) {
  final query = vehicleSearchKey(input.trim());
  if (query.isEmpty) return const <String>[];
  final brands = {...carBrandSuggestions, ...carModelsByBrand.keys};
  final exact = brands.where((brand) => vehicleSearchKey(brand) == query).firstOrNull;
  if (exact != null) {
    return (carModelsByBrand[exact] ?? const <String>[])
        .map((model) => '$exact $model');
  }
  final matches = <String>[
    for (final brand in brands)
      if (vehicleSearchKey(brand).startsWith(query)) brand,
    for (final entry in carModelsByBrand.entries)
      for (final model in entry.value)
        if (vehicleSearchKey('${entry.key} $model').startsWith(query))
          '${entry.key} $model',
  ];
  return matches.take(24);
}

/// Apply the same explicit vehicle-size service price in both owner and customer forms.
double servicePriceForVehicleSize(Map<String, dynamic> service, String? size) {
  final value = switch (size) {
    'sedan' => service['price_sedan'],
    'suv' => service['price_suv'],
    'pickup' => service['price_pickup'],
    _ => null,
  };
  return priceAfterDiscount(value ?? service['price'], service['discount_percent']);
}

/// Infer only well-known vehicle shapes; the user can always correct the size.
String? suggestedCarSize(String info) {
  final key = vehicleSearchKey(info);
  const pickups = ['Ford Ranger','Toyota Hilux','Nissan Navara','Mitsubishi L200','Isuzu D-Max','Volkswagen Amarok','Mazda BT-50','Chevrolet Silverado','Tesla Cybertruck'];
  const suvs = ['Audi Q','BMW X','BMW iX','Toyota RAV4','Toyota C-HR','Toyota Land Cruiser','Toyota Yaris Cross','Hyundai Tucson','Hyundai Santa Fe','Hyundai Kona','Hyundai Bayon','Kia Sportage','Kia Sorento','Kia Stonic','Nissan Qashqai','Nissan Juke','Nissan X-Trail','Dacia Duster','Togg T10X','Volkswagen Tiguan','Volkswagen T-Roc','Volkswagen T-Cross','Ford Kuga','Ford Puma','Honda CR-V','Honda HR-V','Renault Captur','Renault Austral','Renault Kadjar','Peugeot 2008','Peugeot 3008','Peugeot 5008','Volvo XC','Chery Tiggo','Chery Omoda','Land Rover','Jeep','Mercedes-Benz GLA','Mercedes-Benz GLB','Mercedes-Benz GLC','Mercedes-Benz GLE','Tesla Model Y','Tesla Model X','Škoda Kodiaq','Škoda Karoq','Škoda Kamiq','Opel Mokka','Opel Grandland','Opel Crossland','Porsche Cayenne','Porsche Macan','Suzuki Vitara','Suzuki Jimny','MG ZS','MG HS','Kia Niro','Kia EV6','Alfa Romeo Stelvio','Alfa Romeo Tonale','BYD Atto 3','BYD Seal U','BYD Tang','Chevrolet Captiva','Citroën C5 Aircross','Hyundai Ioniq 5','Isuzu MU-X','Lexus NX','Lexus RX','Lexus UX','Mazda CX-3','Mazda CX-5','Mazda CX-30','MINI Countryman','Mitsubishi ASX','Mitsubishi Outlander','Mitsubishi Pajero','Nissan Ariya','SEAT Arona','SEAT Ateca','SEAT Tarraco','Subaru Forester','Subaru XV','Subaru Crosstrek','Suzuki S-Cross','Volkswagen ID.4','Volvo EX30'];
  if (pickups.any((model) => key == vehicleSearchKey(model))) return 'pickup';
  if (suvs.any((model) => key.startsWith(vehicleSearchKey(model)))) return 'suv';
  const small = ['Toyota Corolla','Toyota Yaris','Toyota Camry','Renault Clio','Renault Megane','Renault Fluence','Renault Symbol','Renault Taliant','Fiat Egea','Fiat Tipo','Fiat Linea','Fiat 500','Ford Focus','Ford Fiesta','Volkswagen Golf','Volkswagen Polo','Volkswagen Passat','Honda Civic','Honda City','Honda Accord','Hyundai i10','Hyundai i20','Hyundai i30','Hyundai Accent','Hyundai Elantra','Opel Astra','Opel Corsa','Peugeot 208','Peugeot 308','Tesla Model 3','Togg T10F','Kia Rio','Kia Ceed','Kia Cerato','Kia Picanto','Audi A1','Audi A3','Audi A4','Audi A5','Audi A6','Audi A7','Audi A8','BMW 1 Series','BMW 2 Series','BMW 3 Series','BMW 4 Series','BMW 5 Series','BMW 7 Series','BMW i4','Alfa Romeo Giulia','Alfa Romeo Giulietta','BYD Dolphin','BYD Han','BYD Seal','Chevrolet Aveo','Chevrolet Cruze','Chevrolet Malibu','Chevrolet Spark','Citroën C3','Citroën C4','Citroën C-Elysée','Dacia Logan','Dacia Sandero','Dacia Spring','Fiat Panda','Fiat Punto','Ford Mondeo','Honda Jazz','Lexus ES','Lexus IS','Mazda 2','Mazda 3','Mazda 6','Mercedes-Benz A-Class','Mercedes-Benz B-Class','Mercedes-Benz C-Class','Mercedes-Benz E-Class','Mercedes-Benz S-Class','Mercedes-Benz CLA','MG 3','MG 4','MINI Cooper','MINI Clubman','Mitsubishi Colt','Mitsubishi Space Star','Nissan Micra','Nissan Leaf','Nissan Sunny','Opel Insignia','Peugeot 301','Peugeot 508','Porsche 911','Porsche Panamera','Porsche Taycan','SEAT Ibiza','SEAT Leon','Škoda Fabia','Škoda Octavia','Škoda Scala','Škoda Superb','Subaru Impreza','Suzuki Swift','Tesla Model S','Tofaş Doğan','Tofaş Kartal','Tofaş Şahin','Toyota Auris','Volkswagen Jetta','Volvo S60','Volvo S90','Volvo V40','Volvo V60'];
  if (small.any((model) => key == vehicleSearchKey(model))) return 'sedan';
  return null;
}

bool matchesVehicleSearch(Map<String, dynamic> ticket, String input) {
  final query = vehicleSearchKey(input);
  if (query.isEmpty) return true;
  return ['plate_number','car_info','customer_name','customer_phone','service_name']
      .any((field) => vehicleSearchKey(ticket[field]?.toString() ?? '').contains(query));
}

/// Use the existing database unique request ID for retryable insert operations.
String newClientRequestId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Color ticketStatusColor(String status) => switch (status.toLowerCase()) {
  'booked' => dashboardWaitingBlue,
  'waiting' => dashboardWaitingAmber,
  'washing' => dashboardWashingPurple,
  'ready' || 'at_wash' || 'delivered' => dashboardReadyGreen,
  'picking_up' || 'returning' => dashboardWaitingBlue,
  'cancelled' => dashboardDebtRed,
  _ => dashboardNavy,
};

/// Lighter counterparts are for text/borders on dark panels, not for the
/// colored status-card backgrounds (which retain their white text contrast).
Color ticketStatusForeground(String status) => switch (status.toLowerCase()) {
  'waiting' => const Color(0xFFFDBA74),
  'washing' || 'booked' || 'picking_up' || 'returning' => dashboardBlue,
  'ready' || 'at_wash' || 'delivered' => dashboardSuccess,
  'cancelled' => dashboardDanger,
  _ => dashboardText,
};

class WashDoodleBackground extends StatelessWidget {
  const WashDoodleBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: Theme.of(context).brightness==Brightness.light?const BoxDecoration(color:Color(0xFFF0F4FA)):const BoxDecoration(
      gradient: RadialGradient(
        center: Alignment.topRight,
        radius: 1.3,
        colors: [dashboardGlow, dashboardSand],
        stops: [0, .9],
      ),
    ),
    child: Material(
      type: MaterialType.transparency,
      child: SizedBox.expand(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: child,
        ),
      ),
    ),
  );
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
  final cents = (asDouble(price)*100).round();
  final points = (asDouble(discountPercent).clamp(0,100)*100).round();
  return ((cents*(10000-points)+5000)~/10000)/100;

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

String? normalizedTrackingPhone(String raw) {
  var value = raw.trim();
  for (var digit = 0; digit < 10; digit++) {
    value = value.replaceAll(String.fromCharCode(0x0660 + digit), '$digit')
        .replaceAll(String.fromCharCode(0x06f0 + digit), '$digit');
  }
  value = value.replaceAll(RegExp(r'[\s().-]'), '');
  if (!RegExp(r'^\+?\d+$').hasMatch(value)) return null;
  String digits;
  if (value.startsWith('+')) { digits = value.substring(1); }
  else if (value.startsWith('00')) { digits = value.substring(2); }
  else if (RegExp(r'^0[2-5]\d{9}$').hasMatch(value)) { digits = '90${value.substring(1)}'; }
  else if (RegExp(r'^[2-5]\d{9}$').hasMatch(value)) { digits = '90$value'; }
  else if (RegExp(r'^90[2-5]\d{9}$').hasMatch(value)) { digits = value; }
  else { return null; }
  return RegExp(r'^[1-9]\d{6,14}$').hasMatch(digits) ? digits : null;
}

Uri washBookingLink(Uri base, String washId) {
  final root = base.scheme == 'https' && base.host.isNotEmpty
      ? base.resolve('./')
      : Uri.https('moussaismail9845-collab.github.io', '/beniyika/');
  return root.replace(queryParameters: {'wash': washId});
}

String? linkedWashId(Uri uri) {
  final id = uri.queryParameters['wash'] ?? '';
  return RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',caseSensitive:false)
      .hasMatch(id) ? id.toLowerCase() : null;
}

Uri? trackingWhatsAppUri(AppLocalizations l10n, Map<String, dynamic> ticket) {
  final digits = normalizedTrackingPhone(ticket['customer_phone']?.toString() ?? '');
  final token = ticket['track_token']?.toString().trim() ?? '';
  if (digits == null || !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', caseSensitive: false).hasMatch(token)) {
    return null;
  }
  final link = Uri.https('moussaismail9845-collab.github.io', '/beniyika/', {'track': token});
  return Uri.https('wa.me', '/$digits', {'text': l10n.text('tracking_share_template').replaceAll('{link}',link.toString())});
}

Future<bool> tryOpenTrackingWhatsApp(Uri uri) async {
  if (uri.scheme != 'https' || uri.host != 'wa.me') return false;
  try { return await launchUrl(uri, mode: LaunchMode.externalApplication); }
  catch (_) { return false; }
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

class AccountSettingsPanel extends StatefulWidget {
  const AccountSettingsPanel({super.key, required this.client, this.onBusinessSettings, this.onSignOut, this.businessExtra});
  final SupabaseClient client;
  final VoidCallback? onBusinessSettings;
  final Future<void> Function()? onSignOut;
  final Widget? businessExtra;
  @override
  State<AccountSettingsPanel> createState() => _AccountSettingsPanelState();
}
class _AccountSettingsPanelState extends State<AccountSettingsPanel> {
  bool _signingOut = false;

  Future<void> _chooseLanguage() async {
    final current = Localizations.localeOf(context).languageCode;
    final code = await showChoicePanel<String>(
      context, title: context.l10n.text('language'), current: current,
      choices: AppLocalizations.languageNames,
    );
    if (code != null && mounted) selectedAppLocale.value = Locale(code);
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (widget.onSignOut != null) {
        await widget.onSignOut!();
      } else {
        await widget.client.auth.signOut();
      }
    } catch (error) {
      if (messenger?.mounted == true) messenger!.showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = Localizations.localeOf(context).languageCode;
    final l10n = context.l10n;
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (widget.onBusinessSettings != null) ...[
        Text(l10n.text('business_settings'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(child: ListTile(
          leading: const Icon(Icons.local_car_wash_outlined),
          title: Text(l10n.text('wash_settings')),
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.onBusinessSettings,
        )),
        if (widget.businessExtra != null) widget.businessExtra!,
        const SizedBox(height: 12),
      ],
      Text(l10n.text('account_settings'), style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Card(child: Column(children: [
        const ThemePicker(),
        ListTile(leading: const Icon(Icons.language), title: Text(l10n.text('language')),
          subtitle: Text(AppLocalizations.languageNames[current] ?? current), trailing: const Icon(Icons.chevron_right), onTap: _chooseLanguage),
        const Divider(height: 1),
        ListTile(leading: const Icon(Icons.lock_outline), title: Text(l10n.text('change_password')),
          trailing: const Icon(Icons.chevron_right), onTap: () => showDialog<void>(context: context,builder: (_) => _ChangePasswordDialog(client: widget.client))),
        const Divider(height: 1),
        ListTile(leading: Icon(Icons.logout, color: Theme.of(context).colorScheme.error),
          title: Text(l10n.text('sign_out'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
          trailing: _signingOut ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          onTap: _signingOut ? null : _signOut),
      ])),
    ]);
  }
}

class AccountSettingsAction extends StatelessWidget {
  const AccountSettingsAction({super.key, required this.client});
  final SupabaseClient client;
  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('account-settings-action'),
    tooltip: context.l10n.text('settings'),
    icon: const Icon(Icons.settings_outlined),
    onPressed: () => showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: FractionallySizedBox(heightFactor: .65, child: AccountSettingsPanel(client: client, onSignOut: () async {
        Navigator.of(sheetContext).pop();
        await client.auth.signOut();
      }))),
    ),
  );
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
        color: dashboardPanelRaised,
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
