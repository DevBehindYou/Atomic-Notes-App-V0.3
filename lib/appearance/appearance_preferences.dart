import 'package:hive_ce/hive_ce.dart';

/// The person's theme choice. Kept on this device only: it is cosmetic, never
/// synced, and signing out does not clear it (redesign ADR-004).
enum AppearanceMode { system, light, dark }

/// The launcher app icon variant selectable in Settings -> Appearance.
enum AppIconStyle { light, dark, ember, obsidian }

/// Where appearance choices are kept. Absent, unreadable or unknown values read
/// as [AppearanceMode.system] and [AppIconStyle.light].
abstract interface class AppearanceStore {
  AppearanceMode read();
  Future<void> write(AppearanceMode mode);
  AppIconStyle readAppIcon();
  Future<void> writeAppIcon(AppIconStyle style);
}

/// The device's store: its own Hive box holding the device-local choices. No
/// note, account or vault box is touched.
class HiveAppearanceStore implements AppearanceStore {
  HiveAppearanceStore(this._box);

  static const String boxName = 'appearanceBox';
  static const String key = 'themeMode';
  static const String appIconKey = 'appIcon';

  /// Opens the box. main() runs this once, before the first frame, and only
  /// once theme switching is enabled.
  static Future<HiveAppearanceStore> open() async =>
      HiveAppearanceStore(await Hive.openBox<dynamic>(boxName));

  final Box<dynamic> _box;

  @override
  AppearanceMode read() => decode(_box.get(key));

  @override
  Future<void> write(AppearanceMode mode) => _box.put(key, mode.name);

  @override
  AppIconStyle readAppIcon() => decodeAppIcon(_box.get(appIconKey));

  @override
  Future<void> writeAppIcon(AppIconStyle style) =>
      _box.put(appIconKey, style.name);

  /// The mode stored as [raw]; anything but a known name is System.
  static AppearanceMode decode(Object? raw) {
    for (final mode in AppearanceMode.values) {
      if (mode.name == raw) return mode;
    }
    return AppearanceMode.system;
  }

  /// The app icon stored as [raw]; anything but a known name is Light.
  static AppIconStyle decodeAppIcon(Object? raw) {
    for (final style in AppIconStyle.values) {
      if (style.name == raw) return style;
    }
    return AppIconStyle.light;
  }
}

/// Holds the choices in memory: the app's store until startup opens the
/// device's one, and the store for tests and previews.
class MemoryAppearanceStore implements AppearanceStore {
  MemoryAppearanceStore([
    this.value = AppearanceMode.system,
    this.appIcon = AppIconStyle.light,
  ]);

  AppearanceMode value;
  AppIconStyle appIcon;
  int writes = 0;
  int appIconWrites = 0;

  /// When true, [write] and [writeAppIcon] fail, like a full or locked disk.
  bool failWrites = false;

  /// When true, only [writeAppIcon] fails.
  bool failAppIconWrites = false;

  @override
  AppearanceMode read() => value;

  @override
  Future<void> write(AppearanceMode mode) async {
    writes++;
    if (failWrites) throw StateError('Appearance store unavailable');
    value = mode;
  }

  @override
  AppIconStyle readAppIcon() => appIcon;

  @override
  Future<void> writeAppIcon(AppIconStyle style) async {
    appIconWrites++;
    if (failWrites || failAppIconWrites) {
      throw StateError('Appearance store unavailable');
    }
    appIcon = style;
  }
}
