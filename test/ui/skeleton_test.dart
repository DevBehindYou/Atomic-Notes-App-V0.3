import 'package:atomic_notes/page/home_page.dart' show kNotesSkeleton;
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/ui/cards/atomic_card.dart';
import 'package:atomic_notes/ui/cards/note_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/themed.dart';

void main() {
  test('kNotesSkeleton preserves const NoteSkeleton reference', () {
    expect(kNotesSkeleton, isA<NoteSkeleton>());
  });

  for (final MapEntry(key: name, value: theme) in atomicThemes.entries) {
    final c = theme.extension<AtomicColors>()!;

    testWidgets(
        'NoteSkeleton ($name) renders AtomicCard with theme tokens and hides decorative nodes',
        (tester) async {
      await pumpThemed(tester, kNotesSkeleton, theme: theme);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.byType(AtomicCard), findsWidgets);
      final bars = find.descendant(
        of: find.byType(AtomicCard).first,
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == c.surfaceInset,
        ),
      );
      expect(bars, findsWidgets);

      final rule = find.descendant(
        of: find.byType(AtomicCard).first,
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == c.outline,
        ),
      );
      expect(rule, findsOneWidget);
      expect(tester.getSize(rule).height, 1.0);

      expect(
        find.ancestor(
            of: find.byType(AtomicCard).first,
            matching: find.byType(ExcludeSemantics)),
        findsOneWidget,
      );
    });

    for (final direction in TextDirection.values) {
      testWidgets(
          'NoteSkeleton ($name, ${direction.name}) fits 320 dp at 2.0 text with directional bar alignment',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: Directionality(textDirection: direction, child: child!),
            ),
            home: const Scaffold(body: NoteSkeleton()),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final firstCard = find.byType(AtomicCard).first;
        final cardRect = tester.getRect(firstCard);
        expect(cardRect.left, greaterThanOrEqualTo(0));
        expect(cardRect.right, lessThanOrEqualTo(320));

        final align = tester.widget<FractionallySizedBox>(
          find
              .descendant(
                of: firstCard,
                matching: find.byType(FractionallySizedBox),
              )
              .first,
        );
        expect(align.alignment, AlignmentDirectional.centerStart);
      });
    }
  }
}
