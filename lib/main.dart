import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'pwa_install.dart';
import 'app_language.dart';
import 'admin_dashboard.dart';
import 'customer_dashboard.dart';
import 'dashboard_common.dart';
import 'owner_dashboard.dart';

const _supabaseUrl = 'https://tpxdqwaftkvkibesglqw.supabase.co';
const _supabaseKey = 'sb_publishable_Y2ppf6tn3MZm-kAkWJl4Gg_fkFoC2Ei';
const passwordRecoveryRedirectUrl =
    'https://moussaismail9845-collab.github.io/beniyika/';
const _ink = dashboardNavy;
const _gold = dashboardGold;
const _requestTimeout = Duration(seconds: 20);
const _profileQueryTimeout = Duration(seconds: 5);
const _profileRoles = {'admin', 'owner', 'staff', 'customer'};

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
    final deviceLocale = WidgetsBinding.instance.platformDispatcher.locale;
    return ValueListenableBuilder<Locale?>(
      valueListenable: selectedAppLocale,
      builder: (context, locale, child) {
        final fontFamily = (locale ?? deviceLocale).languageCode == 'ar'
            ? 'Cairo'
            : 'Montserrat';
        return MaterialApp(
          title: 'OtoWash',
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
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
              seedColor: dashboardNavy,
              primary: dashboardNavy,
              onPrimary: Colors.white,
              secondary: dashboardGreen,
              onSecondary: Colors.white,
              tertiary: dashboardBlue,
              onTertiary: Colors.white,
              surface: Colors.white,
              onSurface: dashboardNavy,
              error: dashboardDebtRed,
              onError: Colors.white,
            ),
            scaffoldBackgroundColor: dashboardSand,
            fontFamily: fontFamily,
            textTheme:
                TextTheme(
                  displayLarge: const TextStyle(
                    fontSize: 38,
                    fontWeight: FontWeight.w800,
                  ),
                  headlineLarge: const TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                  ),
                  headlineMedium: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                  ),
                  headlineSmall: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                  ),
                  titleLarge: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                  titleMedium: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                  titleSmall: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                  bodyLarge: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                  bodyMedium: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                  bodySmall: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                  labelLarge: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                  labelMedium: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                  labelSmall: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ).apply(
                  fontFamily: fontFamily,
                  bodyColor: dashboardNavy,
                  displayColor: dashboardNavy,
                ),
            appBarTheme: AppBarTheme(
              backgroundColor: dashboardNavy,
              foregroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              titleTextStyle: TextStyle(
                fontFamily: fontFamily,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            cardTheme: CardThemeData(
              color: Colors.white,
              surfaceTintColor: Colors.transparent,
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 12,
              ),
              labelStyle: const TextStyle(
                color: dashboardNavy,
                fontWeight: FontWeight.w700,
              ),
              hintStyle: const TextStyle(color: dashboardMuted),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: dashboardMuted, width: 1),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: dashboardMuted, width: 1),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                  color: dashboardGreen,
                  width: 2,
                ),
              ),
              errorStyle: const TextStyle(
                color: dashboardDebtRed,
                fontWeight: FontWeight.w700,
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                backgroundColor: dashboardNavy,
                foregroundColor: Colors.white,
                minimumSize: const Size(48, 48),
                animationDuration: const Duration(milliseconds: 170),
                overlayColor: dashboardGreen.withValues(alpha: 0.22),
                textStyle: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                backgroundColor: dashboardBlue,
                foregroundColor: Colors.white,
                minimumSize: const Size(48, 48),
                animationDuration: const Duration(milliseconds: 170),
                overlayColor: dashboardGreen.withValues(alpha: 0.22),
                textStyle: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                foregroundColor: dashboardNavy,
                side: const BorderSide(color: dashboardBlue, width: 1.5),
                minimumSize: const Size(48, 48),
                animationDuration: const Duration(milliseconds: 170),
                overlayColor: dashboardGreen.withValues(alpha: 0.14),
                textStyle: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                foregroundColor: dashboardNavy,
                minimumSize: const Size(48, 48),
                animationDuration: const Duration(milliseconds: 170),
                overlayColor: dashboardGreen.withValues(alpha: 0.14),
                textStyle: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            floatingActionButtonTheme: const FloatingActionButtonThemeData(
              backgroundColor: dashboardGold,
              foregroundColor: dashboardNavy,
            ),
            navigationBarTheme: NavigationBarThemeData(
              backgroundColor: dashboardNavy,
              indicatorColor: dashboardGold,
              labelTextStyle: WidgetStatePropertyAll(
                TextStyle(
                  fontFamily: fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              iconTheme: WidgetStateProperty.resolveWith(
                (states) => IconThemeData(
                  color: states.contains(WidgetState.selected)
                      ? dashboardNavy
                      : Colors.white,
                  size: 24,
                ),
              ),
            ),
            dialogTheme: DialogThemeData(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              titleTextStyle: TextStyle(
                fontFamily: fontFamily,
                color: dashboardNavy,
                fontSize: 23,
                fontWeight: FontWeight.w800,
              ),
              contentTextStyle: TextStyle(
                fontFamily: fontFamily,
                color: dashboardNavy,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
            snackBarTheme: SnackBarThemeData(
              backgroundColor: dashboardNavy,
              contentTextStyle: TextStyle(
                fontFamily: fontFamily,
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            progressIndicatorTheme: const ProgressIndicatorThemeData(
              color: dashboardBlue,
            ),
            dividerColor: dashboardBlue,
            useMaterial3: true,
          ),
          home: Uri.base.queryParameters['track']?.isNotEmpty == true
              ? PublicTrackingScreen(
                  client: client,
                  trackToken: Uri.base.queryParameters['track']!,
                )
              : StreamBuilder<AuthState>(
                  stream: client.auth.onAuthStateChange,
                  builder: (context, snapshot) {
                    final authState = snapshot.data;
                    if (authState?.event == AuthChangeEvent.passwordRecovery) {
                      return PasswordRecoveryScreen(client: client);
                    }
                    final user =
                        authState?.session?.user ?? client.auth.currentUser;
                    if (user != null) {
                      return ProfileScreen(client: client, user: user);
                    }
                    return AuthScreen(client: client);
                  },
                ),
        );
      },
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
          setState(() {
            _isSignUp = false;
            _nameController.clear();
            _passwordController.clear();
          });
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

  Future<void> _sendPasswordReset() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      _showMessage(context.l10n.text('email_invalid'));
      return;
    }
    setState(() => _isLoading = true);
    try {
      await widget.client.auth
          .resetPasswordForEmail(email, redirectTo: passwordRecoveryRedirectUrl)
          .timeout(_requestTimeout);
      if (mounted) _showMessage(context.l10n.text('password_reset_sent'));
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
      body: WashDoodleBackground(
        child: SafeArea(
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
                                color: Color(0x14102A43),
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
                                  children: [
                                    const _CompactBrand(),
                                    _buildForm(),
                                  ],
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
            style: const TextStyle(color: dashboardMuted, fontSize: 16),
          ),
          const PwaInstallAction(showLabel: true),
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
                    backgroundColor: _gold,
                    foregroundColor: _ink,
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
                if (!_isSignUp) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      onPressed: _isLoading ? null : _sendPasswordReset,
                      child: Text(l10n.text('forgot_password')),
                    ),
                  ),
                ],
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
                style: const TextStyle(color: dashboardMuted),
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

class PasswordRecoveryScreen extends StatefulWidget {
  const PasswordRecoveryScreen({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<PasswordRecoveryScreen> createState() => _PasswordRecoveryScreenState();
}

class _PasswordRecoveryScreenState extends State<PasswordRecoveryScreen> {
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
    final message = context.l10n.text('password_updated');
    try {
      await widget.client.auth
          .updateUser(UserAttributes(password: _password.text))
          .timeout(_requestTimeout);
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: WashDoodleBackground(
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          context.l10n.text('recovery_password_title'),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 20),
                        TextFormField(
                          controller: _password,
                          obscureText: true,
                          autofillHints: const [AutofillHints.newPassword],
                          decoration: InputDecoration(
                            labelText: context.l10n.text('new_password'),
                          ),
                          validator: (value) =>
                              value == null || value.length < 6
                              ? context.l10n.text('password_short')
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _confirmation,
                          obscureText: true,
                          autofillHints: const [AutofillHints.newPassword],
                          decoration: InputDecoration(
                            labelText: context.l10n.text(
                              'confirm_new_password',
                            ),
                          ),
                          validator: (value) => value != _password.text
                              ? context.l10n.text('password_mismatch')
                              : null,
                          onFieldSubmitted: (_) => _updatePassword(),
                        ),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: _saving ? null : _updatePassword,
                          child: _saving
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(context.l10n.text('update_password')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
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
          fontSize: 15,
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
            color: selected ? const Color(0xFFFFF2D1) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? dashboardGoldText : dashboardMuted,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              Icon(icon, size: 24, color: selected ? dashboardGoldText : _ink),
              const SizedBox(height: 5),
              Text(
                title,
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(color: dashboardMuted, fontSize: 14),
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
          colors: [dashboardNavy, Color(0xFF244563)],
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
              color: dashboardGold,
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
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 78),
          Row(
            children: [
              const Icon(Icons.check_circle, color: dashboardGold),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  l10n.text('brand_bullet'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.92),
                    fontSize: 16,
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
            color: dark ? const Color(0xFFFFF2D1) : Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(
            Icons.water_drop_rounded,
            color: dashboardGoldText,
            size: 24,
          ),
        ),
        const SizedBox(width: 11),
        Text(
          'OtoWash',
          style: TextStyle(
            color: dark ? _ink : Colors.white,
            fontSize: 22,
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
  late String _role;

  @override
  void initState() {
    super.initState();
    _role = widget.user.userMetadata?['role']?.toString() ?? 'owner';
    unawaited(_syncProfile(widget.user));
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user.id != widget.user.id) {
      _role = widget.user.userMetadata?['role']?.toString() ?? 'owner';
      unawaited(_syncProfile(widget.user));
    }
  }

  Future<void> _syncProfile(User user) async {
    final metadata = user.userMetadata ?? const <String, dynamic>{};
    try {
      final profile = await widget.client
          .from('profiles')
          .select('full_name, phone, role')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(_profileQueryTimeout);
      if (!mounted || widget.user.id != user.id) return;

      if (profile != null) {
        final role = profile['role']?.toString();
        if (role != null && role != _role) {
          setState(() => _role = role);
        }
        return;
      }

      final name = metadata['full_name'];
      final role = metadata['role']?.toString();
      if (name is String &&
          name.trim().isNotEmpty &&
          _profileRoles.contains(role)) {
        await widget.client
            .from('profiles')
            .upsert({
              'id': user.id,
              'full_name': name.trim(),
              'phone': metadata['phone'],
              'role': role,
            }, onConflict: 'id')
            .timeout(_profileQueryTimeout);
        return;
      }

      debugPrint('No profile row found; continuing with account metadata.');
    } catch (error, stackTrace) {
      debugPrint('Background profile sync failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_role) {
      'admin' => AdminDashboard(client: widget.client, user: widget.user),
      'owner' => OwnerDashboard(client: widget.client, user: widget.user),
      'staff' => OwnerDashboard(
        client: widget.client,
        user: widget.user,
        isStaff: true,
        staffWashId: widget.user.userMetadata?['wash_id']?.toString(),
      ),
      'customer' => CustomerDashboard(client: widget.client, user: widget.user),
      _ => Scaffold(
        appBar: AppBar(
          title: const Text('OtoWash'),
          actions: const [LanguageSwitcher()],
        ),
        body: WashDoodleBackground(
          child: Center(child: Text(context.l10n.text('unknown_role'))),
        ),
      ),
    };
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
