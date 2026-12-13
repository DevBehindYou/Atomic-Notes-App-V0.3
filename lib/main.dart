import 'dart:async';
import 'mascot/mascot_runtime.dart';
import 'page/endpage/mascot_settings_page.dart';

import 'package:atomic_notes/appearance/appearance_controller.dart';
import 'package:atomic_notes/authentication/auth_pages/login_page.dart';
import 'package:atomic_notes/authentication/auth_services/session_guard.dart';
import 'package:atomic_notes/platform/browser_preview_gate.dart';
import 'package:atomic_notes/state/app_bloc_observer.dart';
import 'package:atomic_notes/state/app_blocs.dart';
import 'package:atomic_notes/page/endpage/about_us_page.dart';
import 'package:atomic_notes/page/endpage/bio_auth_page.dart';
import 'package:atomic_notes/page/endpage/cloud_sync_page.dart';
import 'package:atomic_notes/page/endpage/cloud_notes_page.dart';
import 'package:atomic_notes/page/endpage/danger_zone_page.dart';
import 'package:atomic_notes/page/endpage/developer_about_page.dart';
import 'package:atomic_notes/page/endpage/encryption_page.dart';
import 'package:atomic_notes/page/endpage/energy_page.dart';
import 'package:atomic_notes/page/endpage/user_sessions_page.dart';
import 'package:atomic_notes/page/endpage/recycle_bin_page.dart';
import 'package:atomic_notes/page/endpage/vault_unlock_page.dart';
import 'package:atomic_notes/page/endpage/edit_profile_page.dart';
import 'package:atomic_notes/page/endpage/t_and_c_page.dart';
import 'package:atomic_notes/page/endpage/two_factor_gate_page.dart';
import 'package:atomic_notes/page/endpage/two_factor_page.dart';
import 'package:atomic_notes/page/home_page.dart';
import 'package:atomic_notes/page/endpage/lock_screen.dart';
import 'package:atomic_notes/page/logout_screen.dart';
import 'package:atomic_notes/page/main_page.dart';
import 'package:atomic_notes/page/endpage/notifications_page.dart';
import 'package:atomic_notes/page/settings_page.dart';
import 'package:atomic_notes/page/splash_screen.dart';
import 'package:atomic_notes/page/account_cache_recovery_page.dart';
import 'package:atomic_notes/page/startup_failed_page.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/ui/gallery/component_gallery.dart';
import 'package:atomic_notes/utility/intropages/onboarding_screen.dart';
import 'package:atomic_notes/utility/intropages/energy_intro_screen.dart';
import 'package:atomic_notes/utility/startup_sequence.dart';
import 'package:atomic_notes/utility/startup_trace.dart';
import 'package:bloc/bloc.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// The startup failure screen lives in lib/page; main.dart keeps exporting it.
export 'package:atomic_notes/page/startup_failed_page.dart'
    show StartupFailedApp;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // W1 compile proof only. Do not initialize native auth, secure storage,
  // Hive, vault state or repositories on browsers before their release gates.
  if (kIsWeb) {
    runApp(const BrowserPreviewGate());
    return;
  }
  Bloc.observer = const AppBlocObserver();
  // Opt-in phase timing (--dart-define=ATOMIC_STARTUP_TRACE=true, never in
  // release). Off, each step below runs exactly as written.
  final trace = StartupTrace.fromEnvironment();

  try {
    await runStartupSequence(const StartupServices(), trace);
  } catch (error) {
    trace.finish();
    // This used to be `exit(0)`: the app vanished on launch with no message,
    // indistinguishable from a crash and impossible to report.
    runApp(StartupFailedApp(error: error.toString()));
    return;
  }

  trace.finish();
  runApp(const MascotScope(child: MyApp()));
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.appearance});

  /// Replaced in tests; the app uses the choice read at startup.
  final AppearanceController? appearance;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  AppearanceController get _appearance =>
      widget.appearance ?? AppearanceController.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Start the central auth-state guard once, for the life of the app. It
    // owns the sign-out -> reset-to-login transition from anywhere.
    SessionGuard.attach();
  }

  @override
  void didChangeAccessibilityFeatures() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SessionGuard.detach();
    super.dispose();
  }

  bool _reducedMotion(BuildContext context) {
    if (AtomicMotion.reduced(context)) return true;
    final features =
        View.maybeOf(context)?.platformDispatcher.accessibilityFeatures ??
            WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
    return features.disableAnimations || features.accessibleNavigation;
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = _reducedMotion(context);
    // Only MaterialApp listens: a theme change must not rebuild the blocs.
    return AppearanceScope(
      controller: _appearance,
      child: AppBlocs(
        child: ListenableBuilder(
          listenable: _appearance,
          builder: (context, _) => MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AtomicTheme.light,
            darkTheme: AtomicTheme.dark,
            themeMode: _appearance.themeMode,
            themeAnimationDuration:
                reducedMotion ? Duration.zero : kThemeAnimationDuration,
            builder: (context, child) {
              final c = context.colors;
              final base = c.isDark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark;
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: base.copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: c.canvas,
                  systemNavigationBarIconBrightness:
                      c.isDark ? Brightness.light : Brightness.dark,
                  systemNavigationBarContrastEnforced: false,
                ),
                child: child ?? const SizedBox.shrink(),
              );
            },
            // Shared with SessionGuard so a sign-out can reset the stack even when it
            // happens off-screen (a background token refresh failing).
            navigatorKey: SessionGuard.navigatorKey,
            initialRoute: '/splashpage',
            routes: {
              '/loginpage': (context) => const LoginPage(),
              '/homepage': (context) => const HomePage(),
              '/splashpage': (context) => const SplashPage(),
              '/account-cache-recovery': (context) =>
                  const AccountCacheRecoveryPage(),
              '/loggedout': (context) => const LoggedOutScreen(),
              '/mainpage': (context) => const MainPage(),
              '/settingspage': (context) => const SettingsPage(),
              '/mascot': (context) {
                final scope = MascotScope.maybeOf(context);
                if (scope == null) {
                  return const Scaffold(
                      body: Center(child: Text('Mascot settings unavailable')));
                }
                return MascotSettingsPage(
                    preferences: scope.preferences, resolver: scope.resolver);
              },
              '/onboardingscreen': (context) => const OnBoardingScreen(),
              '/energyintro': (context) => const EnergyIntroScreen(),
              '/appinfo': (context) => const AppInfo(),
              '/developer': (context) => const DeveloperAboutPage(),
              '/lockscreen': (context) => const LockScreen(),
              '/twofactor': (context) => const TwoFactorPage(),
              '/twofactorgate': (context) => const TwoFactorGatePage(),
              '/dangerzone': (context) => const DangerZonePage(),
              '/cloudnotes': (context) => const CloudNotesPage(),
              '/recyclebin': (context) => const RecycleBinPage(),
              '/cloudsyncpage': (context) => const CloudSyncPage(),
              '/biompage': (context) => const BioAuthPage(),
              '/encryptionpage': (context) => const EncryptionPage(),
              '/energypage': (context) => const EnergyPage(),
              '/usersessions': (context) => const UserSessionsPage(),
              '/notifications': (context) => const NotificationsPage(),
              '/vaultunlock': (context) => VaultUnlockPage(
                    // `arguments: true` means the splash sent the user here at
                    // launch, so unlocking continues into the app.
                    fromStartup:
                        ModalRoute.of(context)?.settings.arguments == true,
                  ),
              '/tcpage': (context) => const TCPage(),
              '/editprofilepage': (context) => const EditProfilePage(),
              // Debug builds only; empty in profile and release.
              ...ComponentGallery.debugRoutes,
            },
          ),
        ),
      ),
    );
  }
}
