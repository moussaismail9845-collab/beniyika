import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'app_language.dart';
import 'admin_dashboard.dart';
import 'customer_dashboard.dart';
import 'owner_dashboard.dart';

const _supabaseUrl = 'https://tpxdqwaftkvkibesglqw.supabase.co';
const _supabaseKey = 'sb_publishable_Y2ppf6tn3MZm-kAkWJl4Gg_fkFoC2Ei';
const _ink = Color(0xFF173B3A);
const _teal = Color(0xFF178F83);
const _requestTimeout = Duration(seconds: 20);
const _profileQueryTimeout = Duration(seconds: 5);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Supabase.initialize(
      url: _supabaseUrl,
      publishableKey: _supabaseKey,
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        autoRefreshToken: true,
      ),
    ).timeout(const Duration(seconds: 5));
  } catch (error, stackTrace) {
    debugPrint('Supabase initialization did not complete: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
  runApp(MyApp(client: Supabase.instance.client));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, required this.client});

  final SupabaseClient client;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale?>(
      valueListenable: selectedAppLocale,
      builder: (context, locale, child) => MaterialApp(
        title: 'Beni Yıka',
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          fl.GlobalWidgetsLocalizations.delegate,
        ],
        localeResolutionCallback: (deviceLocale, supportedLocales) {
          for (final supported in supportedLocales) {
            if (supported.languageCode == deviceLocale?.languageCode) {
              return supported;
            }
          }
          return const Locale('tr');
        },
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: _teal,
            primary: _teal,
            surface: Colors.white,
          ),
          scaffoldBackgroundColor: const Color(0xFFF3F7F5),
          useMaterial3: true,
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFFF6F8F7),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 17,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFFE7ECE9)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: _teal, width: 1.5),
            ),
          ),
        ),
        home: Uri.base.queryParameters['track']?.isNotEmpty == true
            ? PublicTrackingScreen(
                client: client,
                trackToken: Uri.base.queryParameters['track']!,
              )
            : StreamBuilder<AuthState>(
                stream: client.auth.onAuthStateChange,
                builder: (context, snapshot) {
                  final user =
                      snapshot.data?.session?.user ?? client.auth.currentUser;
                  if (user != null) {
                    return ProfileScreen(client: client, user: user);
                  }
                  return AuthScreen(client: client);
                },
              ),
      ),
    );
  }
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isSignUp = false;
  bool _isLoading = false;
  bool _obscurePassword = true;
  String _role = 'customer';

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isLoading = true);
    try {
      if (_isSignUp) {
        final name = _nameController.text.trim();
        final response = await widget.client.auth
            .signUp(
              email: _emailController.text.trim(),
              password: _passwordController.text,
              data: {'full_name': name, 'role': _role},
            )
            .timeout(_requestTimeout);
        final user = response.user;
        if (user == null) {
          throw StateError('signup_failed');
        }
        if (response.session != null) {
          await widget.client
              .from('profiles')
              .upsert({
                'id': user.id,
                'full_name': name,
                'role': _role,
              }, onConflict: 'id')
              .timeout(_requestTimeout);
        } else if (mounted) {
          _showMessage(context.l10n.text('signup_created'));
        }
      } else {
        await widget.client.auth
            .signInWithPassword(
              email: _emailController.text.trim(),
              password: _passwordController.text,
            )
            .timeout(_requestTimeout);
      }
    } catch (error) {
      if (mounted) _showMessage(_friendlyError(error));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _friendlyError(Object error) {
    if (error is AuthException) return error.message;
    if (error is PostgrestException) return error.message;
    if (error is StateError) {
      return error.message == 'signup_failed'
          ? context.l10n.text('signup_failed')
          : error.message;
    }
    return context.l10n.text('operation_error');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            return Stack(
              children: [
                SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: wide ? 32 : 20,
                    vertical: wide ? 64 : 56,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1050),
                      child: Container(
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(28),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x14173B3A),
                              blurRadius: 40,
                              offset: Offset(0, 18),
                            ),
                          ],
                        ),
                        child: wide
                            ? Row(
                                children: [
                                  Expanded(flex: 5, child: _buildForm()),
                                  const Expanded(
                                    flex: 4,
                                    child: _WelcomePanel(),
                                  ),
                                ],
                              )
                            : Column(
                                children: [const _CompactBrand(), _buildForm()],
                              ),
                      ),
                    ),
                  ),
                ),
                PositionedDirectional(
                  top: 4,
                  end: 8,
                  child: Row(
                    children: [
                      TextButton.icon(
                        onPressed: () => _showGuide(context),
                        icon: const Icon(Icons.help_outline),
                        label: Text(context.l10n.text('guide')),
                      ),
                      const LanguageSwitcher(),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildForm() {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 34, 32, 34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.text(_isSignUp ? 'create_account' : 'welcome_back'),
            style: const TextStyle(
              color: _ink,
              fontSize: 27,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _isSignUp
                ? l10n.text('signup_subtitle')
                : l10n.text('login_subtitle'),
            style: const TextStyle(color: Color(0xFF788781), fontSize: 14),
          ),
          const SizedBox(height: 26),
          Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_isSignUp) ...[
                  _FieldLabel(l10n.text('full_name')),
                  TextFormField(
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      hintText: l10n.text('name_hint'),
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                    validator: (value) {
                      if (_isSignUp &&
                          (value == null || value.trim().isEmpty)) {
                        return l10n.text('name_required');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),
                  _FieldLabel(l10n.text('account_type')),
                  Row(
                    children: [
                      Expanded(
                        child: _RoleOption(
                          title: l10n.text('customer'),
                          subtitle: l10n.text('customer_subtitle'),
                          icon: Icons.local_laundry_service_outlined,
                          selected: _role == 'customer',
                          onTap: () => setState(() => _role = 'customer'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _RoleOption(
                          title: l10n.text('owner'),
                          subtitle: l10n.text('owner_subtitle'),
                          icon: Icons.storefront_outlined,
                          selected: _role == 'owner',
                          onTap: () => setState(() => _role = 'owner'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                ],
                _FieldLabel(l10n.text('email')),
                TextFormField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(
                    hintText: l10n.text('email_hint'),
                    prefixIcon: Icon(Icons.email_outlined),
                  ),
                  validator: (value) {
                    final email = value?.trim() ?? '';
                    if (email.isEmpty || !email.contains('@')) {
                      return l10n.text('email_invalid');
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 18),
                _FieldLabel(l10n.text('password')),
                TextFormField(
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  autofillHints: _isSignUp
                      ? const [AutofillHints.newPassword]
                      : const [AutofillHints.password],
                  onFieldSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    hintText: l10n.text('password_hint'),
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword
                          ? l10n.text('show_password')
                          : l10n.text('hide_password'),
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: (value) {
                    if (value == null || value.length < 6) {
                      return l10n.text('password_short');
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 26),
                FilledButton(
                  onPressed: _isLoading ? null : _submit,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    backgroundColor: _teal,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          height: 22,
                          width: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          l10n.text(_isSignUp ? 'sign_up' : 'sign_in'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l10n.text(_isSignUp ? 'have_account' : 'no_account'),
                style: const TextStyle(color: Color(0xFF788781)),
              ),
              TextButton(
                onPressed: _isLoading
                    ? null
                    : () => setState(() {
                        _isSignUp = !_isSignUp;
                        _formKey.currentState?.reset();
                      }),
                child: Text(
                  l10n.text(_isSignUp ? 'sign_in' : 'sign_up'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        label,
        style: const TextStyle(
          color: _ink,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _RoleOption extends StatelessWidget {
  const _RoleOption({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFEAF6F3) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? _teal : const Color(0xFFE7ECE9),
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              Icon(icon, size: 22, color: selected ? _teal : _ink),
              const SizedBox(height: 5),
              Text(
                title,
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(color: Color(0xFF788781), fontSize: 10),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactBrand extends StatelessWidget {
  const _CompactBrand();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 30),
      child: Center(child: _BrandMark(dark: true)),
    );
  }
}

class _WelcomePanel extends StatelessWidget {
  const _WelcomePanel();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      constraints: const BoxConstraints(minHeight: 650),
      padding: const EdgeInsets.all(42),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF1FA293), Color(0xFF126C66)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _BrandMark(),
          const SizedBox(height: 78),
          Container(
            height: 68,
            width: 68,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Icon(
              Icons.water_drop_outlined,
              color: Colors.white,
              size: 36,
            ),
          ),
          const SizedBox(height: 28),
          Text(
            l10n.text('brand_title'),
            style: TextStyle(
              color: Colors.white,
              fontSize: 34,
              height: 1.35,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            l10n.text('brand_body'),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.84),
              height: 1.8,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 78),
          Row(
            children: [
              const Icon(Icons.check_circle, color: Color(0xFFA6E5CC)),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  l10n.text('brand_bullet'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.92),
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({this.dark = false});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 42,
          width: 42,
          decoration: BoxDecoration(
            color: dark ? const Color(0xFFE7F5F1) : Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(
            Icons.water_drop_rounded,
            color: dark ? _teal : const Color(0xFF168578),
            size: 24,
          ),
        ),
        const SizedBox(width: 11),
        Text(
          'Beni Yıka',
          style: TextStyle(
            color: dark ? _ink : Colors.white,
            fontSize: 21,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.client, required this.user});

  final SupabaseClient client;
  final User user;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late Future<Map<String, dynamic>> _profile;
  Object? _profileLoadError;
  bool _profileErrorShown = false;

  @override
  void initState() {
    super.initState();
    _profile = _loadProfile();
  }

  Future<Map<String, dynamic>> _loadProfile() async {
    try {
      final profile = await widget.client
          .from('profiles')
          .select('full_name, phone, role')
          .eq('id', widget.user.id)
          .maybeSingle()
          .timeout(_profileQueryTimeout);
      if (profile != null) return profile;

      final metadata = widget.user.userMetadata ?? const <String, dynamic>{};
      final name = metadata['full_name'];
      final role = metadata['role'];
      if (name is String &&
          name.trim().isNotEmpty &&
          const ['admin', 'owner', 'staff', 'customer'].contains(role)) {
        await widget.client
            .from('profiles')
            .upsert({
              'id': widget.user.id,
              'full_name': name.trim(),
              'phone': metadata['phone'],
              'role': role,
            }, onConflict: 'id')
            .timeout(_profileQueryTimeout);
        return {
          'full_name': name.trim(),
          'phone': metadata['phone'],
          'role': role,
        };
      }

      return _profileFallback(StateError('profile_missing'));
    } catch (error) {
      return _profileFallback(error);
    }
  }

  Map<String, dynamic> _profileFallback(Object error) {
    _profileLoadError = error;
    return {'role': widget.user.userMetadata?['role'] ?? 'owner'};
  }

  void _showProfileFallbackMessage(BuildContext context) {
    final error = _profileLoadError;
    if (error == null || _profileErrorShown) return;
    _profileErrorShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final detail = error is TimeoutException
          ? 'Profile query timed out after 5 seconds.'
          : error is PostgrestException
          ? error.message
          : error is AuthException
          ? error.message
          : error is StateError && error.message == 'profile_missing'
          ? context.l10n.text('profile_missing')
          : error.toString();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 12),
            content: Text(
              'Profile lookup failed: $detail '
              'Opening your dashboard using account metadata.',
            ),
          ),
        );
    });
  }

  void _retryProfile() {
    setState(() {
      _profileLoadError = null;
      _profileErrorShown = false;
      _profile = _loadProfile();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _profile,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Beni Yıka'),
              actions: [
                IconButton(
                  tooltip: context.l10n.text('sign_out'),
                  onPressed: widget.client.auth.signOut,
                  icon: const Icon(Icons.logout),
                ),
              ],
            ),
            body: _ProfileError(error: snapshot.error!, onRetry: _retryProfile),
          );
        }
        if (!snapshot.hasData) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Beni Yıka'),
              actions: [
                IconButton(
                  tooltip: context.l10n.text('sign_out'),
                  onPressed: widget.client.auth.signOut,
                  icon: const Icon(Icons.logout),
                ),
              ],
            ),
            body: Center(child: CircularProgressIndicator()),
          );
        }
        _showProfileFallbackMessage(context);
        final profile = snapshot.data!;
        return switch (profile['role']) {
          'admin' => AdminDashboard(client: widget.client, user: widget.user),
          'owner' => OwnerDashboard(client: widget.client, user: widget.user),
          'staff' => OwnerDashboard(
            client: widget.client,
            user: widget.user,
            isStaff: true,
            staffWashId: widget.user.userMetadata?['wash_id']?.toString(),
          ),
          'customer' => CustomerDashboard(
            client: widget.client,
            user: widget.user,
          ),
          _ => Scaffold(
            appBar: AppBar(
              title: const Text('Beni Yıka'),
              actions: const [LanguageSwitcher()],
            ),
            body: Center(child: Text(context.l10n.text('unknown_role'))),
          ),
        };
      },
    );
  }
}

String _errorMessage(Object error, BuildContext context) {
  if (error is AuthException) return error.message;
  if (error is PostgrestException) return error.message;
  if (error is StateError) {
    return error.message == 'profile_missing'
        ? context.l10n.text('profile_missing')
        : error.message.toString();
  }
  return context.l10n.text('operation_error');
}

class _ProfileError extends StatelessWidget {
  const _ProfileError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 42),
          const SizedBox(height: 12),
          Text(
            error is StateError && error.toString().contains('profile_missing')
                ? context.l10n.text('profile_missing')
                : error is AuthException || error is PostgrestException
                ? _errorMessage(error, context)
                : context.l10n.text('load_error'),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(context.l10n.text('retry')),
          ),
        ],
      ),
    );
  }
}

Future<void> _showGuide(BuildContext context) async {
  final l10n = context.l10n;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.text('guide')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.text('guide_owner_title'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(l10n.guideSections[0]),
              const SizedBox(height: 20),
              Text(
                l10n.text('guide_customer_title'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(l10n.guideSections[1]),
              const SizedBox(height: 20),
              Text(l10n.guideSections[2]),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.text('close')),
        ),
      ],
    ),
  );
}
