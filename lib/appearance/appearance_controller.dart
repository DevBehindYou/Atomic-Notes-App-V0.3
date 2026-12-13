import 'package:atomic_notes/appearance/app_icon_service.dart';
import 'package:atomic_notes/appearance/appearance_preferences.dart';
import 'package:flutter/material.dart';

/// Whether the app may leave the light theme yet.
///
/// Every screen and overlay has migrated onto [AtomicColors] and theme-aware
/// styles, so M9 enables light/dark/system switching and startup restoration.
const bool kAtomicThemeSwitchingEnabled = true;

/// Holds the person's [AppearanceMode] and [AppIconStyle], mapping theme to a
/// [ThemeMode] and syncing launcher icon changes with Android.
///
/// Without a store (until [init] has run: while switching is disabled, or
/// when the device's store could not be opened) the choice starts as System /
/// Light and lasts only until the app closes.
class AppearanceController extends ValueNotifier<AppearanceMode> {
  AppearanceController({
    AppearanceStore? store,
    this.themeSwitchingEnabled = kAtomicThemeSwitchingEnabled,
    AppIconApplier? applyAppIcon,
    AppIconReader? readPlatformAppIcon,
  })  : _store = store,
        _applyAppIcon = applyAppIcon ?? AppIconService.apply,
        _readPlatformAppIcon =
            readPlatformAppIcon ?? AppIconService.readCurrent,
        appIcon = ValueNotifier<AppIconStyle>(
          store?.readAppIcon() ?? AppIconStyle.light,
        ),
        super(store?.read() ?? AppearanceMode.system);

  static final AppearanceController instance = AppearanceController();

  AppearanceStore? _store;
  final AppIconApplier _applyAppIcon;
  final AppIconReader _readPlatformAppIcon;

  /// Selected Android launcher icon variant.
  final ValueNotifier<AppIconStyle> appIcon;

  /// Injected so tests can exercise the mapping after M9.
  final bool themeSwitchingEnabled;

  /// What `MaterialApp.themeMode` uses now.
  ThemeMode get themeMode {
    if (!themeSwitchingEnabled) return ThemeMode.light;
    return switch (value) {
      AppearanceMode.system => ThemeMode.system,
      AppearanceMode.light => ThemeMode.light,
      AppearanceMode.dark => ThemeMode.dark,
    };
  }

  /// Opens the device's store and reads the stored choices. A startup step
  /// (see runStartupSequence), so the first themed frame already uses it.
  /// A failure leaves the controller without a store and the current choice
  /// in place, and is rethrown for startup to log.
  Future<void> init(
      {Future<AppearanceStore> Function() open =
          HiveAppearanceStore.open}) async {
    final store = await open();
    _store = store;
    value = store.read();
    final savedIcon = store.readAppIcon();
    final platformIcon = await _readPlatformAppIcon();
    if (platformIcon != null &&
        platformIcon != savedIcon &&
        !await _applyAppIcon(savedIcon)) {
      // Preserve the preference for the next launch but show the active alias.
      appIcon.value = await _readPlatformAppIcon() ?? platformIcon;
      return;
    }
    appIcon.value = savedIcon;
  }

  /// Applies [mode] at once and keeps it. Returns false when it could not be
  /// kept; the choice still applies until the app closes.
  Future<bool> setMode(AppearanceMode mode) async {
    value = mode;
    final store = _store;
    if (store == null) return false;
    try {
      await store.write(mode);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Switches the launcher icon to [style] and persists the choice.
  ///
  /// Returns `applied`: false when Android rejected/lacks the icon switch (no
  /// state change is claimed), and `persisted`: false when disk storage failed
  /// after switching.
  Future<({bool applied, bool persisted})> setAppIcon(
      AppIconStyle style) async {
    final applied = await _applyAppIcon(style);
    if (!applied) {
      return (applied: false, persisted: false);
    }
    appIcon.value = style;
    final store = _store;
    if (store == null) return (applied: true, persisted: false);
    try {
      await store.writeAppIcon(style);
      return (applied: true, persisted: true);
    } catch (_) {
      return (applied: true, persisted: false);
    }
  }

  @override
  void dispose() {
    appIcon.dispose();
    super.dispose();
  }
}

/// Makes the [AppearanceController] reachable from Settings without threading
/// it through constructors.
class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({
    super.key,
    required AppearanceController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}
