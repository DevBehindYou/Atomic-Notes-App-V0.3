// Optional test-only wrapper. The ordinary acceptance target and the
// production app are unchanged.
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'device_acceptance/guard.dart';
import 'device_acceptance/main.dart' as acceptance;
import 'ux_frame_window.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_frameSamplesAllowed()) {
    final window = AcceptanceFrameWindow();
    WidgetsBinding.instance.addTimingsCallback(window.record);
    developer.registerExtension(
      'ext.atomicAcceptance.frameSamples',
      (_, parameters) async {
        if (parameters['reset'] == 'true') window.reset();
        return developer.ServiceExtensionResponse.result(jsonEncode({
          'mode': kProfileMode ? 'profile' : 'debug',
          ...window.snapshot(includeSamples: parameters['samples'] == 'true'),
        }));
      },
    );
  }
  await acceptance.main();
}

bool _frameSamplesAllowed() {
  try {
    acceptanceBase(
      const String.fromEnvironment('API_BASE_URL'),
      enabled: const bool.fromEnvironment('ATOMIC_DEVICE_ACCEPTANCE'),
      release: kReleaseMode,
    );
    return true;
  } on StateError {
    // The existing acceptance entry point handles invalid configuration.
    return false;
  }
}
