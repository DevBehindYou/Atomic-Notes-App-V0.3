import 'package:atomic_notes/appearance/appearance_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef AppIconApplier = Future<bool> Function(AppIconStyle style);
typedef AppIconReader = Future<AppIconStyle?> Function();

/// Switches the Android launcher icon between [AppIconStyle.light] and
/// [AppIconStyle.dark] via `<activity-alias>` components in MainActivity.kt.
///
/// Platforms without an implementation report failure instead of pretending.
class AppIconService {
  AppIconService._();

  static const MethodChannel channel =
      MethodChannel('com.notes.atomic/app_icon');

  static Future<bool> apply(AppIconStyle style) async {
    try {
      await channel.invokeMethod<void>(
        'setIcon',
        <String, String>{'icon': style.name},
      );
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('AppIconService: ${e.code}');
      return false;
    }
  }

  static Future<AppIconStyle?> readCurrent() async {
    try {
      final raw = await channel.invokeMethod<String>('getIcon');
      if (raw == AppIconStyle.dark.name) return AppIconStyle.dark;
      if (raw == AppIconStyle.light.name) return AppIconStyle.light;
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('AppIconService.readCurrent: ${e.code}');
      return null;
    }
  }
}
