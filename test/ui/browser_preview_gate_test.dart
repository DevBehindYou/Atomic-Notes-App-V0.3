import 'package:atomic_notes/platform/browser_preview_gate.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final platformBrightness in Brightness.values) {
    final name = platformBrightness.name;
    final expected =
        platformBrightness == Brightness.dark ? AtomicColors.dark : AtomicColors.light;

    testWidgets(
        'BrowserPreviewGate ($name) renders 1 dp ColoredBox rule with AtomicColors and stays non-interactive',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 800);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.platformBrightnessTestValue = platformBrightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      await tester.pumpWidget(const BrowserPreviewGate());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, expected.canvas);

      final eyebrow = find.text('ATOMIC NOTES / WEB');
      final headline = find.text('WEBAPP IN DEVELOPMENT');
      final body = find.textContaining('This preview cannot open, edit or sync notes.');
      expect(eyebrow, findsOneWidget);
      expect(headline, findsOneWidget);
      expect(body, findsOneWidget);

      expect(tester.widget<Text>(eyebrow).style?.color, expected.textSecondary);
      expect(tester.widget<Text>(eyebrow).style?.fontFamily, AtomicFonts.sans);
      expect(tester.widget<Text>(headline).style?.color, expected.textPrimary);
      expect(tester.widget<Text>(headline).style?.fontFamily, AtomicFonts.sans);
      expect(tester.widget<Text>(body).style?.color, expected.textPrimary);

      final ruleFinder = find.descendant(
        of: find.byType(BrowserPreviewGate),
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == expected.textPrimary,
        ),
      );
      expect(ruleFinder, findsOneWidget);
      final ruleRect = tester.getRect(ruleFinder);
      final eyebrowRect = tester.getRect(eyebrow);
      final headlineRect = tester.getRect(headline);
      expect(ruleRect.height, 1.0);
      expect(ruleRect.width, greaterThanOrEqualTo(eyebrowRect.width));
      expect(ruleRect.top, greaterThan(eyebrowRect.bottom));
      expect(headlineRect.top, greaterThan(ruleRect.bottom));

      // Gate remains non-interactive with no interactive controls or navigation.
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    });

    for (final direction in TextDirection.values) {
      testWidgets(
          'BrowserPreviewGate ($name, ${direction.name}) fits 320 dp at 2.0 text and clears padding',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.platformBrightnessTestValue = platformBrightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await tester.pumpWidget(
          Directionality(
            textDirection: direction,
            child: const BrowserPreviewGate(),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final eyebrowRect = tester.getRect(find.text('ATOMIC NOTES / WEB'));
        final headlineRect = tester.getRect(find.text('WEBAPP IN DEVELOPMENT'));
        final bodyRect = tester.getRect(
            find.textContaining('Continue using the Android app'));
        final ruleRect = tester.getRect(find.descendant(
          of: find.byType(BrowserPreviewGate),
          matching: find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == expected.textPrimary,
          ),
        ));
        expect(eyebrowRect.top, greaterThanOrEqualTo(24));
        expect(eyebrowRect.right, lessThanOrEqualTo(320));
        expect(ruleRect.height, 1.0);
        expect(ruleRect.left, greaterThanOrEqualTo(0));
        expect(ruleRect.right, lessThanOrEqualTo(320));
        expect(headlineRect.right, lessThanOrEqualTo(320));
        expect(bodyRect.right, lessThanOrEqualTo(320));
      });
    }
  }
}
