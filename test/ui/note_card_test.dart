import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/database/note_document.dart';
import 'package:atomic_notes/database/note_projection.dart';
import 'package:atomic_notes/page/home_page.dart';
import 'package:atomic_notes/page/notes_editor_page.dart';
import 'package:atomic_notes/state/notes/notes_bloc.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/buttons/atomic_fab.dart';
import 'package:atomic_notes/ui/chips/status_chip.dart';
import 'package:atomic_notes/ui/controls/atomic_checkbox.dart';
import 'package:atomic_notes/ui/rows/checklist_row.dart';
import 'package:atomic_notes/ui/cards/note_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_notes_source.dart';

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
          of: find.byType(NoteCard),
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
        child: NoteCard(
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
        child: NoteCard(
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
        child: NoteCard(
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
            child: NoteCard(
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
            child: NoteCard(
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
            child: NoteCard(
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
        final expectedSurface =
            entry.key == 'light' ? AtomicPalette.black : AtomicPalette.gray50;
        final expectedTitle =
            entry.key == 'light' ? AtomicPalette.white : AtomicPalette.black;
        expect(box.color, expectedSurface);
        expect(
          tester.widget<Text>(find.text('Urgent plan')).style!.color,
          expectedTitle,
        );
        expect(find.text('Imp'), findsOneWidget);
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
            child: NoteCard(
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
        expect(find.text('Imp'), findsOneWidget);
        expect(find.byIcon(AtomicIcons.starFilled), findsOneWidget);
        expect(
          tester.widget<StatusChip>(find.byType(StatusChip)).tone,
          StatusTone.inverse,
        );
      },
    );
  }

  testWidgets('featured photos share one row while grid cards stay unchanged',
      (tester) async {
    final base = Note(
        id: 'photos', title: 'Field records', pinned: true, important: true);
    final doc = NoteDocument.fromNote(base)..replaceText(0, 'Notebook');
    for (var i = 0; i < 3; i++) {
      doc.insertImageAfter(i, _sampleJpegBase64);
    }
    Future<void> show(bool featured) => tester.pumpWidget(_harness(
          theme: AtomicTheme.dark,
          child: SizedBox(
              width: 353,
              child: NoteCard(
                note: doc.toNote(base),
                featured: featured,
                selected: false,
                selectionMode: false,
                onTap: () {},
                onLongPress: () {},
                onToggleItem: (_) {},
              )),
        ));
    await show(false);
    expect(find.text('Image'), findsNWidgets(3));
    final regular = tester.getSize(find.byType(NoteCard)).height;
    await show(true);
    expect(find.text('3 images'), findsOneWidget);
    expect(find.byIcon(AtomicIcons.photo), findsOneWidget);
    expect(find.byIcon(AtomicIcons.pinFilled), findsOneWidget);
    expect(find.text('Imp'), findsOneWidget);
    expect(
        tester.getSize(find.byType(NoteCard)).height, lessThan(regular - 32));
    expect(doc.lines.where((line) => line.isImage), hasLength(3));
  });

  testWidgets('featured grouped photos preserve the next checkbox index',
      (tester) async {
    final base = Note(id: 'group', title: 'Review', pinned: true);
    final doc = NoteDocument.fromNote(base)
      ..replaceText(0, 'Checklist')
      ..insertImageAfter(0, _sampleJpegBase64)
      ..insertImageAfter(1, _sampleJpegBase64)
      ..insertChecklistAfter(2)
      ..replaceText(3, 'Inspect');
    final toggles = <int>[];
    await tester.pumpWidget(_harness(
      theme: AtomicTheme.light,
      child: NoteCard(
        note: doc.toNote(base),
        featured: true,
        selected: false,
        selectionMode: false,
        onTap: () {},
        onLongPress: () {},
        onToggleItem: toggles.add,
      ),
    ));
    expect(find.text('2 images'), findsOneWidget);
    await tester.tap(find.text('Inspect'));
    expect(toggles, [3]);
  });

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
              child: NoteCard(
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

  testWidgets('supports keyboard activation and keyboard long-press selection',
      (
    tester,
  ) async {
    var tapped = 0;
    var longPressed = 0;
    final note = Note(id: 'kbd', title: 'Keyboard card', body: 'Details');
    await tester.pumpWidget(
      _harness(
        theme: AtomicTheme.light,
        child: NoteCard(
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

  testWidgets(
      'featured checklist card renders horizontal white pills and +N more', (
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
        child: NoteCard(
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
              child: NoteCard(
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
          final cardRect = tester.getRect(find.byType(NoteCard));
          expect(cardRect.left, greaterThanOrEqualTo(0));
          expect(cardRect.right, lessThanOrEqualTo(320));
          expect(find.byIcon(AtomicIcons.check), findsOneWidget);
        },
      );
    }
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'plain to-do card bounds 300-word item to 2 lines at 320 dp and scale $scale with full semantics and 48 dp target',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final shortText = List.filled(30, 'review').join(' ');
        final longText = List.filled(300, 'review').join(' ');
        final toggles = <int>[];
        var cardTaps = 0;

        Future<double> pumpTodo(String text,
            {bool selectionMode = false}) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AtomicTheme.light,
              home: Scaffold(
                body: ListView(
                  children: [
                    NoteCard(
                      note: Note(
                        id: 'bounded-plain',
                        title: 'Runbook items',
                        kind: NoteKind.todo,
                        items: [TodoItem(text: text)],
                      ),
                      selected: false,
                      selectionMode: selectionMode,
                      onTap: () => cardTaps++,
                      onLongPress: () {},
                      onToggleItem: toggles.add,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          return tester.getSize(find.byType(NoteCard)).height;
        }

        final shortHeight = await pumpTodo(shortText);
        final longHeight = await pumpTodo(longText);
        expect(longHeight, lessThanOrEqualTo(shortHeight + 4));
        expect(tester.takeException(), isNull);

        final textFinder = find.text(longText);
        expect(textFinder, findsOneWidget);
        final textWidget = tester.widget<Text>(textFinder);
        expect(textWidget.data, longText);
        expect(textWidget.maxLines, 2);
        expect(textWidget.overflow, TextOverflow.ellipsis);

        final paragraph = tester.renderObject<RenderParagraph>(textFinder);
        expect(paragraph.didExceedMaxLines, isTrue);

        final semHandle = tester.ensureSemantics();
        expect(find.bySemanticsLabel('Complete $longText'), findsOneWidget);
        semHandle.dispose();

        final pillGesture = find
            .ancestor(of: textFinder, matching: find.byType(GestureDetector))
            .first;
        expect(tester.getSize(pillGesture).height, greaterThanOrEqualTo(48));
        await tester.tap(pillGesture);
        expect(toggles, [0]);
        expect(cardTaps, 0);

        await pumpTodo(longText, selectionMode: true);
        await tester.tap(textFinder);
        expect(toggles, [0]);
        expect(cardTaps, 1);
      },
    );
  }

  testWidgets(
    'mixed document bounds 300-word checklist line while preserving index, selection suppression, and semantics',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 680);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final shortText = List.filled(30, 'inspect').join(' ');
      final longText = List.filled(300, 'inspect').join(' ');

      Note buildMixed(String checklistItem) {
        final base = Note(id: 'mixed-long', title: 'Site audit');
        final doc = NoteDocument.fromNote(base)
          ..replaceText(0, 'Opening summary')
          ..insertChecklistAfter(0)
          ..replaceText(1, checklistItem);
        final idx2 = doc.insertChecklistAfter(1);
        doc.replaceText(idx2, 'Second check');
        return doc.toNote(base);
      }

      final toggles = <int>[];
      var cardTaps = 0;

      Future<double> pumpMixed(Note n, {bool selectionMode = false}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AtomicTheme.dark,
            home: Scaffold(
              body: ListView(
                children: [
                  NoteCard(
                    note: n,
                    projection: NoteProjection.fromNote(n),
                    selected: selectionMode,
                    selectionMode: selectionMode,
                    onTap: () => cardTaps++,
                    onLongPress: () {},
                    onToggleItem: toggles.add,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester.getSize(find.byType(NoteCard)).height;
      }

      final shortHeight = await pumpMixed(buildMixed(shortText));
      final longHeight = await pumpMixed(buildMixed(longText));
      expect(longHeight, lessThanOrEqualTo(shortHeight + 4));
      expect(tester.takeException(), isNull);

      final longFinder = find.text(longText);
      expect(longFinder, findsOneWidget);
      final longWidget = tester.widget<Text>(longFinder);
      expect(longWidget.maxLines, 2);
      expect(longWidget.overflow, TextOverflow.ellipsis);
      expect(
        tester.renderObject<RenderParagraph>(longFinder).didExceedMaxLines,
        isTrue,
      );

      final semHandle = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Complete $longText'), findsOneWidget);
      semHandle.dispose();

      await tester.tap(longFinder);
      await tester.tap(find.text('Second check'));
      expect(toggles, [1, 2]);
      expect(cardTaps, 0);

      await pumpMixed(buildMixed(longText), selectionMode: true);
      await tester.tap(longFinder);
      expect(toggles, [1, 2]);
      expect(cardTaps, 1);
    },
  );

  for (final themeEntry in {
    'light': AtomicTheme.light,
    'dark': AtomicTheme.dark,
  }.entries) {
    testWidgets(
      '${themeEntry.key}: featured horizontal pills clamp width and 2 lines at 320 dp 2.0x text and keep Beta tappable',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 680);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final shortText = List.filled(30, 'deploy').join(' ');
        final longText = List.filled(300, 'deploy').join(' ');
        final toggled = <int>[];
        var cardTaps = 0;

        Future<double> pumpFeatured(
          String firstItem, {
          bool selectionMode = false,
        }) async {
          final n = Note(
            id: 'feat-long',
            title: 'Release runbook',
            pinned: true,
            kind: NoteKind.todo,
            items: [TodoItem(text: firstItem), TodoItem(text: 'Beta')],
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: themeEntry.value,
              home: Scaffold(
                body: ListView(
                  children: [
                    NoteCard(
                      note: n,
                      featured: true,
                      selected: selectionMode,
                      selectionMode: selectionMode,
                      onTap: () => cardTaps++,
                      onLongPress: () {},
                      onToggleItem: toggled.add,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          return tester.getSize(find.byType(NoteCard)).height;
        }

        final shortHeight = await pumpFeatured(shortText);
        final longHeight = await pumpFeatured(longText);
        expect(longHeight, lessThanOrEqualTo(shortHeight + 4));
        expect(tester.takeException(), isNull);

        final longFinder = find.text(longText);
        final longTextWidget = tester.widget<Text>(longFinder);
        expect(longTextWidget.maxLines, 2);
        expect(longTextWidget.overflow, TextOverflow.ellipsis);
        final paragraph = tester.renderObject<RenderParagraph>(longFinder);
        expect(paragraph.didExceedMaxLines, isTrue);
        expect(paragraph.size.width.isFinite, isTrue);
        expect(paragraph.size.width, lessThanOrEqualTo(260));

        final semHandle = tester.ensureSemantics();
        expect(find.bySemanticsLabel('Complete $longText'), findsOneWidget);
        semHandle.dispose();

        final pillGesture = find
            .ancestor(of: longFinder, matching: find.byType(GestureDetector))
            .first;
        expect(tester.getSize(pillGesture).height, greaterThanOrEqualTo(48));

        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(-250, 0),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Beta'));
        expect(toggled, [1]);
        expect(cardTaps, 0);

        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(250, 0),
        );
        await tester.pumpAndSettle();
        await pumpFeatured(longText, selectionMode: true);
        await tester.tap(longFinder);
        expect(toggled, [1]);
        expect(cardTaps, 1);
      },
    );
  }

  for (final themeEntry in {
    'light': (AtomicTheme.light, AtomicColors.light),
    'dark': (AtomicTheme.dark, AtomicColors.dark),
  }.entries) {
    final (theme, c) = themeEntry.value;
    testWidgets(
      '${themeEntry.key}: Home 320 dp 2.0x text preserves stored casing, ADR-009 contrast, FAB clearance, and full item in editor',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        final longItem = List.filled(300, 'verification').join(' ');
        final source = FakeNotesSource(
          notes: [
            syncedNote(
              'n1',
              title: 'Alpha note',
              body: 'First card body',
              createdAt: DateTime.utc(2026, 9, 4),
            ),
            syncedNote(
              'n2',
              title: 'Middle checklist',
              kind: NoteKind.todo,
              items: [TodoItem(text: longItem)],
              createdAt: DateTime.utc(2026, 9, 3),
            ),
            Note(
              id: 'n3',
              title: 'Weekly triage',
              kind: NoteKind.todo,
              important: true,
              dirty: false,
              items: [TodoItem(text: longItem)],
              createdAt: DateTime.utc(2026, 9, 2),
              updatedAt: DateTime.utc(2026, 9, 2),
            ),
          ],
        );
        final bloc = NotesBloc(
          source: source,
          isSyncEnabled: () => false,
          isOnline: () async => false,
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await bloc.close();
          source.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2.0),
              ),
              child: child!,
            ),
            home: BlocProvider<NotesBloc>.value(
              value: bloc,
              child: HomePage(now: () => DateTime(2026, 9, 4, 12)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();

        for (var i = 0; i < 4; i++) {
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -600),
          );
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);

        expect(find.text('Weekly triage'), findsOneWidget);
        expect(find.text('WEEKLY TRIAGE'), findsNothing);
        final lastCardFinder = find.byKey(const ValueKey('n3'));
        final titleText = tester.widget<Text>(find.text('Weekly triage'));
        expect(titleText.style?.color, c.importantTitle);
        expect(
          _contrast(c.importantTitle, c.inverseSurface),
          greaterThanOrEqualTo(4.5),
        );

        final lastRect = tester.getRect(lastCardFinder);
        final fabRect = tester.getRect(find.byType(AtomicFab));
        expect(lastRect.bottom, lessThanOrEqualTo(fabRect.top));

        await tester.tap(find.text('Weekly triage'));
        await tester.pumpAndSettle();
        expect(find.byType(NotesEditorPage), findsOneWidget);

        final editor = tester.widget<NotesEditorPage>(
          find.byType(NotesEditorPage),
        );
        expect(editor.note.items.single.text, longItem);

        final itemLocator = find.byWidgetPredicate(
          (w) => w is NoteFieldLocator && w.name == 'note-item-0',
          skipOffstage: false,
        );
        final editorScroll = find.descendant(
          of: find.byType(NotesEditorPage),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          itemLocator,
          150,
          scrollable: editorScroll.first,
        );
        await tester.pumpAndSettle();

        final fields = tester
            .widgetList<TextField>(
              find.descendant(
                of: itemLocator,
                matching: find.byType(TextField, skipOffstage: false),
                skipOffstage: false,
              ),
            )
            .where((f) => f.controller?.text == longItem)
            .toList();
        expect(fields, hasLength(1));
        expect(fields.single.maxLines, isNull);
      },
    );
  }
}
