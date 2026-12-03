import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/database/note_document.dart';
import 'package:atomic_notes/database/note_projection.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/chips/status_chip.dart';
import 'package:atomic_notes/ui/controls/atomic_checkbox.dart';
import 'package:atomic_notes/ui/rows/checklist_row.dart';
import 'package:atomic_notes/utility/component/notes_builder.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final String _sampleJpegBase64 = base64Encode(const [
  0xff,
  0xd8,
  0xff,
  0xc0,
  0,
  8,
  8,
  0,
  1,
  0,
  1,
  1,
  0xff,
  0xd9,
]);

double _contrast(Color fg, Color bg) {
  final a = fg.computeLuminance();
  final b = bg.computeLuminance();
  return (a > b ? a + 0.05 : b + 0.05) / (a > b ? b + 0.05 : a + 0.05);
}

Widget _harness({
  required ThemeData theme,
  required Widget child,
  TextDirection direction = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: theme,
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(AtomicSpace.x4),
          child: child,
        ),
      ),
    ),
  );
}

BoxDecoration _cardBox(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: find.byType(NotesBulder),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );
  return box.decoration as BoxDecoration;
}

void main() {
  testWidgets('preserves user stored title casing and blank fallback', (
    tester,
  ) async {
    final shopping = Note(
      id: 'case-1',
      title: 'Shopping list',
      body: 'milk, API v2 keys',
    );
    await tester.pumpWidget(
      _harness(
        theme: AtomicTheme.light,
        child: NotesBulder(
          note: shopping,
          selected: false,
          selectionMode: false,
          onTap: () {},
          onLongPress: () {},
          onToggleItem: (_) {},
        ),
      ),
    );
    expect(find.text('Shopping list'), findsOneWidget);
    expect(find.text('SHOPPING LIST'), findsNothing);
    expect(
      tester.widget<Text>(find.text('Shopping list')).style?.fontFamily,
      AtomicFonts.sans,
    );

    final caps = Note(id: 'case-2', title: 'Q4 API v2');
    await tester.pumpWidget(
      _harness(
        theme: AtomicTheme.light,
        child: NotesBulder(
          note: caps,
          selected: false,
          selectionMode: false,
          onTap: () {},
          onLongPress: () {},
          onToggleItem: (_) {},
        ),
      ),
    );
    expect(find.text('Q4 API v2'), findsOneWidget);

    final untitled = Note(id: 'case-3', title: '   ', body: 'Only body');
    await tester.pumpWidget(
      _harness(
        theme: AtomicTheme.light,
        child: NotesBulder(
          note: untitled,
          selected: false,
          selectionMode: false,
          onTap: () {},
          onLongPress: () {},
          onToggleItem: (_) {},
        ),
      ),
    );
    expect(find.text('Untitled'), findsOneWidget);
    expect(find.text('UNTITLED'), findsNothing);
  });

  for (final entry in {
    'light': (AtomicTheme.light, AtomicColors.light),
    'dark': (AtomicTheme.dark, AtomicColors.dark),
  }.entries) {
    final (theme, c) = entry.value;

    testWidgets(
      '${entry.key}: renders standard, pinned/featured, important, and featured+important variants with >= 4.5 contrast and hides tags',
      (tester) async {
        // 1. Standard note.
        final baseDoc = NoteDocument.fromNote(
          Note(
            id: 'std',
            title: 'Standard card',
            body: 'Body text',
            updatedAt: DateTime(2025, 3, 14),
            dirty: true,
          ),
        )..setTags(['PrivateTag']);
        final std = baseDoc.toNote(
          Note(
            id: 'std',
            title: 'Standard card',
            body: 'Body text',
            updatedAt: DateTime(2025, 3, 14),
            dirty: true,
          ),
        );
        await tester.pumpWidget(
          _harness(
            theme: theme,
            child: NotesBulder(
              note: std,
              projection: NoteProjection.fromNote(std),
              selected: false,
              selectionMode: false,
              onTap: () {},
              onLongPress: () {},
              onToggleItem: (_) {},
            ),
          ),
        );
        var box = _cardBox(tester);
        expect(box.color, c.surface);
        expect(box.borderRadius, AtomicRadius.largeAll);
        expect(box.border != null, entry.key == 'light');
        expect(find.byIcon(AtomicIcons.cloudUpload), findsOneWidget);
        expect(find.textContaining('PrivateTag'), findsNothing);
        expect(
          _contrast(
            tester.widget<Text>(find.text('Standard card')).style!.color!,
            box.color!,
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(
            tester.widget<Text>(find.text('Body text')).style!.color!,
            box.color!,
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(
            tester.widget<Text>(find.text('2025 Mar 14')).style!.color!,
            box.color!,
          ),
          greaterThanOrEqualTo(4.5),
        );

        // 2. Pinned + Featured note.
        final feat = Note(
          id: 'feat',
          title: 'Pinned focus',
          body: 'Top card body',
          pinned: true,
          updatedAt: DateTime(2025, 3, 14),
        );
        await tester.pumpWidget(
          _harness(
            theme: theme,
            child: NotesBulder(
              note: feat,
              featured: true,
              selected: false,
              selectionMode: false,
              onTap: () {},
              onLongPress: () {},
              onToggleItem: (_) {},
            ),
          ),
        );
        box = _cardBox(tester);
        expect(box.color, c.accent);
        expect(find.byIcon(AtomicIcons.pinFilled), findsOneWidget);
        expect(
          tester.widget<Text>(find.text('Pinned focus')).style!.color,
          c.onAccent,
        );
        expect(
          _contrast(
            tester.widget<Text>(find.text('Pinned focus')).style!.color!,
            box.color!,
          ),
          greaterThanOrEqualTo(4.5),
        );

        // 3. Important note (ADR-009: light=dark surface/white title, dark=light surface/black title).
        final imp = Note(
          id: 'imp',
          title: 'Urgent plan',
          body: 'Critical note',
          kind: NoteKind.todo,
          items: [TodoItem(text: 'First step')],
          important: true,
          updatedAt: DateTime(2025, 3, 14),
        );
        await tester.pumpWidget(
          _harness(
            theme: theme,
            child: NotesBulder(
              note: imp,
              selected: false,
              selectionMode: false,
              onTap: () {},
              onLongPress: () {},
              onToggleItem: (_) {},
            ),
          ),
        );
        box = _cardBox(tester);
        expect(box.color, c.inverseSurface);
        final expectedSurface = entry.key == 'light'
            ? AtomicPalette.black
            : AtomicPalette.gray50;
        final expectedTitle = entry.key == 'light'
            ? AtomicPalette.white
            : AtomicPalette.black;
        expect(box.color, expectedSurface);
        expect(
          tester.widget<Text>(find.text('Urgent plan')).style!.color,
          expectedTitle,
        );
        expect(find.text('Important'), findsOneWidget);
        expect(find.byIcon(AtomicIcons.starFilled), findsOneWidget);
        expect(
          _contrast(expectedTitle, expectedSurface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          tester.widget<ChecklistRow>(find.byType(ChecklistRow)).tone,
          CheckboxTone.important,
        );

        // 4. Featured AND Important combined: accent card + inverse Important chip.
        final featImp = Note(
          id: 'fi',
          title: 'Featured urgent',
          body: 'Combined states',
          pinned: true,
          important: true,
          updatedAt: DateTime(2025, 3, 14),
        );
        await tester.pumpWidget(
          _harness(
            theme: theme,
            child: NotesBulder(
              note: featImp,
              featured: true,
              selected: false,
              selectionMode: false,
              onTap: () {},
              onLongPress: () {},
              onToggleItem: (_) {},
            ),
          ),
        );
        box = _cardBox(tester);
        expect(box.color, c.accent);
        expect(find.byIcon(AtomicIcons.pinFilled), findsOneWidget);
        expect(find.byIcon(AtomicIcons.starFilled), findsOneWidget);
        expect(
          tester.widget<StatusChip>(find.byType(StatusChip)).tone,
          StatusTone.inverse,
        );
      },
    );
  }

  testWidgets(
    'mixed note preview keeps order, image icon, checklist index mapping, and selection suppression',
    (tester) async {
      final base = Note(id: 'mix', title: 'Field log');
      final doc = NoteDocument.fromNote(base)
        ..setTags(['HiddenTag'])
        ..replaceText(0, 'Opening observation')
        ..insertChecklistAfter(0)
        ..replaceText(1, 'Verify valve')
        ..insertImageAfter(1, _sampleJpegBase64);
      final line3 = doc.insertTextAfter(2);
      doc.replaceText(line3, 'Closing summary');
      final line4 = doc.insertTextAfter(line3);
      doc.replaceText(line4, 'Extra hidden fifth line');
      final mixed = doc.toNote(base);
      final projection = NoteProjection.fromNote(mixed);
      final toggles = <int>[];
      var cardTaps = 0;

      Future<void> pumpCard(bool selecting, bool selected) => tester.pumpWidget(
        _harness(
          theme: AtomicTheme.light,
          child: NotesBulder(
            note: mixed,
            projection: projection,
            selected: selected,
            selectionMode: selecting,
            onTap: () => cardTaps++,
            onLongPress: () {},
            onToggleItem: toggles.add,
          ),
        ),
      );

      await pumpCard(false, false);
      expect(find.text('Field log'), findsOneWidget);
      expect(find.text('Opening observation'), findsOneWidget);
      expect(find.text('Verify valve'), findsOneWidget);
      expect(find.byIcon(AtomicIcons.photo), findsOneWidget);
      expect(find.text('Closing summary'), findsOneWidget);
      expect(find.text('+1 more'), findsOneWidget);
      expect(find.text('0/1'), findsOneWidget);
      expect(find.textContaining('HiddenTag'), findsNothing);

      // Tapping the checklist item maps to NoteDocument line index 1, not card tap.
      await tester.tap(find.text('Verify valve'));
      expect(toggles, [1]);
      expect(cardTaps, 0);

      // In selection mode: check badge appears and checklist tap selects card instead.
      final semHandle = tester.ensureSemantics();
      await pumpCard(true, true);
      expect(find.byIcon(AtomicIcons.check), findsOneWidget);
      final semantics = tester.getSemantics(
        find.bySemanticsLabel(RegExp(r'^Field log, Note')),
      );
      expect(semantics.flagsCollection.isSelected, Tristate.isTrue);
      await tester.tap(find.text('Verify valve'));
      expect(toggles, [1]);
      expect(cardTaps, 1);
      semHandle.dispose();
    },
  );

  testWidgets('supports keyboard activation and keyboard long-press selection', (
    tester,
  ) async {
    var tapped = 0;
    var longPressed = 0;
    final note = Note(id: 'kbd', title: 'Keyboard card', body: 'Details');
    await tester.pumpWidget(
      _harness(
        theme: AtomicTheme.light,
        child: NotesBulder(
          note: note,
          selected: false,
          selectionMode: false,
          onTap: () => tapped++,
          onLongPress: () => longPressed++,
          onToggleItem: (_) {},
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tapped, 1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(longPressed, 1);
  });

  testWidgets('featured checklist card renders horizontal white pills and +N more', (
    tester,
  ) async {
    final todo = Note(
      id: 'feat-todo',
      title: 'Featured checklist',
      pinned: true,
      kind: NoteKind.todo,
      items: [
        TodoItem(text: 'Alpha', done: true),
        TodoItem(text: 'Beta'),
        TodoItem(text: 'Gamma'),
        TodoItem(text: 'Delta'),
        TodoItem(text: 'Epsilon'),
      ],
    );
    final toggled = <int>[];
    await tester.pumpWidget(
      _harness(
        theme: AtomicTheme.dark,
        child: NotesBulder(
          note: todo,
          featured: true,
          selected: false,
          selectionMode: false,
          onTap: () {},
          onLongPress: () {},
          onToggleItem: toggled.add,
        ),
      ),
    );
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(find.text('+1 more'), findsOneWidget);
    expect(find.text('1/5'), findsOneWidget);
    expect(
      tester.widget<ChecklistRow>(find.byType(ChecklistRow).first).tone,
      CheckboxTone.featured,
    );
    await tester.tap(find.text('Beta'));
    expect(toggled, [1]);
  });

  for (final themeEntry in {
    'light': AtomicTheme.light,
    'dark': AtomicTheme.dark,
  }.entries) {
    for (final direction in TextDirection.values) {
      testWidgets(
        '320 dp, 2.0 text, ${themeEntry.key}, ${direction.name}: card fits cleanly without overflow',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 680);
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final note = Note(
            id: 'narrow',
            title: 'Important Checklist',
            pinned: true,
            important: true,
            dirty: true,
            kind: NoteKind.todo,
            items: [TodoItem(text: 'Longer item label'), TodoItem(text: 'Two')],
            updatedAt: DateTime(2025, 3, 14),
          );
          await tester.pumpWidget(
            _harness(
              theme: themeEntry.value,
              direction: direction,
              child: NotesBulder(
                note: note,
                selected: true,
                selectionMode: true,
                onTap: () {},
                onLongPress: () {},
                onToggleItem: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            Directionality.of(
              tester.element(find.text('Important Checklist')),
            ),
            direction,
          );
          final cardRect = tester.getRect(find.byType(NotesBulder));
          expect(cardRect.left, greaterThanOrEqualTo(0));
          expect(cardRect.right, lessThanOrEqualTo(320));
          expect(find.byIcon(AtomicIcons.check), findsOneWidget);
        },
      );
    }
  }
}
