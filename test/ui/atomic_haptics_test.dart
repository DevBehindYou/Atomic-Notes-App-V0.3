// Haptic dispatch contracts and reduced-motion independence (Target-UI-Architecture D7).

import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/ui/motion/atomic_haptics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<String?> recordHaptics() {
    final calls = <String?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add(call.arguments as String?);
      }
      return null;
    });
    addTearDown(() {
      AtomicHaptics.enabled = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    return calls;
  }

  group('AtomicHaptics', () {
    test('none dispatches no platform vibrate call', () async {
      final calls = recordHaptics();

      await AtomicHaptics.play(AtomicHaptic.none);

      expect(calls, isEmpty);
    });

    test('maps selection, light, and medium to platform haptic types',
        () async {
      final calls = recordHaptics();

      await AtomicHaptics.play(AtomicHaptic.selection);
      await AtomicHaptics.play(AtomicHaptic.light);
      await AtomicHaptics.play(AtomicHaptic.medium);

      expect(calls, <String>[
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
        'HapticFeedbackType.mediumImpact',
      ]);
    });

    test('enabled = false suppresses selection, light, and medium', () async {
      final calls = recordHaptics();
      AtomicHaptics.enabled = false;

      await AtomicHaptics.play(AtomicHaptic.none);
      await AtomicHaptics.play(AtomicHaptic.selection);
      await AtomicHaptics.play(AtomicHaptic.light);
      await AtomicHaptics.play(AtomicHaptic.medium);

      expect(calls, isEmpty);
    });

    testWidgets(
        'D7: reduced motion affects animation timing without suppressing haptics',
        (tester) async {
      final calls = recordHaptics();
      late bool motionReduced;

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(
              builder: (context) {
                motionReduced = AtomicMotion.reduced(context);
                return Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => AtomicHaptics.play(AtomicHaptic.medium),
                    child: const SizedBox(width: 48, height: 48),
                  ),
                );
              },
            ),
          ),
        ),
      );

      expect(motionReduced, isTrue);
      await tester.tap(find.byType(GestureDetector));
      await tester.pump();

      expect(calls, <String>['HapticFeedbackType.mediumImpact']);
    });
  });
}
