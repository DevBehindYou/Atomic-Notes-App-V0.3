import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/database/note_document.dart';
import 'package:atomic_notes/page/notes_editor_page.dart';
import 'package:atomic_notes/ui/buttons/atomic_icon_button.dart';
import 'package:atomic_notes/ui/controls/atomic_checkbox.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> openEditor(
  WidgetTester tester,
  Note note, {
  double scale = 1,
  Size size = const Size(390, 844),
  double keyboard = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (_) => NotesEditorPage(note: note),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

/// Finds an editor text field by name: a line's position name (`note-body`,
/// `note-text-N`, `note-item-N`) or a fixed key such as `note-title`.
Finder field(String name) => _lineName.hasMatch(name)
    ? find.descendant(
        of: find.byWidgetPredicate(
            (widget) => widget is NoteFieldLocator && widget.name == name,
            description: 'line field "$name"'),
        matching: find.byType(TextField))
    : find.byKey(ValueKey(name));

final _lineName = RegExp(r'^note-(body|text-\d+|item-\d+)$');

/// Opens the editor's "…" menu and chooses [item].
Future<void> chooseMenuItem(WidgetTester tester, String item) async {
  await tester.tap(find.byTooltip('More actions'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('editor_text_save', (tester) async {
    final note = Note.create();
    await openEditor(tester, note);
    await tester.enterText(field('note-title'), 'Morning');
    await tester.enterText(field('note-body'), 'Three things to protect');
    await tester.tap(find.byTooltip('Pin note'));
    await tester.pump();
    expect(note.title, isEmpty);
    expect(note.pinned, isFalse);
    expect(find.text('5 words'), findsOneWidget);
    expect(find.text('Unsaved changes'), findsOneWidget);
    expect(find.text('Saved on this device'), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(note.title, 'Morning');
    expect(note.body, 'Three things to protect');
    expect(note.pinned, isTrue);
    expect(find.byType(NotesEditorPage), findsNothing);
  });

  testWidgets('editor_cancel_preserves_original', (tester) async {
    final note = Note(id: 'existing', title: 'Original', body: 'Keep me');
    final before = note.toMap();
    await openEditor(tester, note);
    await tester.enterText(field('note-body'), 'Draft');
    await tester.tap(find.byTooltip('Pin note'));
    await tester.tap(find.byTooltip('Back to notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(field('note-body')).controller!.text,
      'Draft',
    );
    await tester.tap(find.byTooltip('Back to notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(note.toMap(), before);
    expect(find.byType(NotesEditorPage), findsNothing);
  });

  testWidgets('editor_system_back_save', (tester) async {
    final note = Note.create();
    await openEditor(tester, note);
    await tester.enterText(field('note-body'), 'Keep this draft');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Save your changes?'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(note.body, 'Keep this draft');
    expect(find.byType(NotesEditorPage), findsNothing);
  });

  testWidgets('checklist button adds after current text without converting it',
      (tester) async {
    final note = Note(id: 'existing', body: 'First\nSecond');
    await openEditor(tester, note);
    final body = tester.widget<TextField>(field('note-body')).controller!;
    await tester.tap(field('note-body'));
    body.selection = const TextSelection.collapsed(offset: 2);
    await tester.tap(find.byTooltip('Add checklist line'));
    await tester.pumpAndSettle();
    expect(body.text, 'First');
    expect(tester.widget<TextField>(field('note-text-2')).controller!.text,
        'Second');
    await tester.enterText(field('note-item-1'), 'Task');
    await tester.tap(find.byType(AtomicCheckbox).first);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(note.kind, NoteKind.text);
    expect(NoteDocument.isEncoded(note), isTrue);
    expect(note.body, 'First\n- [x] Task\nSecond');
    await openEditor(tester, note);
    expect(
        tester
            .widget<AtomicCheckbox>(find.byType(AtomicCheckbox).first)
            .checked,
        isTrue);
    expect(
        tester.widget<TextField>(field('note-body')).controller!.text, 'First');
    expect(tester.widget<TextField>(field('note-text-2')).controller!.text,
        'Second');
  });

  testWidgets('text button after checklist preserves done and duplicate rows',
      (tester) async {
    final note = Note(id: 'todo', kind: NoteKind.todo, items: [
      TodoItem(text: 'Same', done: true),
      TodoItem(text: ''),
      TodoItem(text: 'Same'),
    ]);
    await openEditor(tester, note);
    await tester.tap(field('note-item-0'));
    await tester.tap(find.byTooltip('Add text line'));
    await tester.pumpAndSettle();
    await tester.enterText(field('note-text-1'), 'Context');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(note.kind, NoteKind.text);
    expect(NoteDocument.isEncoded(note), isTrue);
    expect(note.body, '- [x] Same\nContext\n- [ ] Same');
  });

  testWidgets('editor_copy_blank_row_does_not_mutate_draft', (tester) async {
    final note = Note(
      id: 'existing',
      kind: NoteKind.todo,
      items: [
        TodoItem(text: 'First'),
        TodoItem(text: ''),
        TodoItem(text: 'Last', done: true),
      ],
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await openEditor(tester, note);
    await chooseMenuItem(tester, 'Copy note');
    expect(copied, '[ ] First\n[ ] \n[x] Last');
    expect(note.items, hasLength(3));
    await tester.enterText(field('note-item-2'), 'Edited last');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(note.items.map((item) => item.text), ['First', 'Edited last']);
    expect(note.items.last.done, isTrue);
  });

  testWidgets('mixed draft copy and discard leave original untouched',
      (tester) async {
    final note = Note(id: 'existing', body: 'Intro');
    final before = note.toMap();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await openEditor(tester, note);
    await tester.tap(field('note-body'));
    await tester.tap(find.byTooltip('Add checklist line'));
    await tester.pumpAndSettle();
    await tester.enterText(field('note-item-1'), 'Task');
    await chooseMenuItem(tester, 'Copy note');
    expect(copied, 'Intro\n- [ ] Task');
    await tester.tap(find.byTooltip('Back to notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(note.toMap(), before);
  });

  testWidgets('legacy checklist Done drops blank items and retains body',
      (tester) async {
    final note = Note(
        id: 'existing',
        kind: NoteKind.todo,
        body: 'Legacy\nbody',
        items: [TodoItem(text: ''), TodoItem(text: 'Same', done: true)]);
    await openEditor(tester, note);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(note.kind, NoteKind.todo);
    expect(note.body, 'Legacy\nbody');
    expect(note.items.map((item) => item.text), ['Same']);
    expect(note.items.single.done, isTrue);
  });

  testWidgets('Done removes empty blocks from repeated toolbar switches',
      (tester) async {
    final note = Note(id: 'toolbar-sequence', body: 'Opening context');
    await openEditor(tester, note);
    await tester.tap(field('note-body'));
    for (final action in [
      'Add checklist line',
      'Add text line',
      'Add checklist line',
      'Add text line',
    ]) {
      await tester.tap(find.byTooltip(action));
      await tester.pumpAndSettle();
    }
    await tester.enterText(field('note-text-4'), 'After four toolbar taps');
    expect(find.byType(AtomicCheckbox), findsNWidgets(2));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(note.body, 'Opening context\nAfter four toolbar taps');
    expect(note.items, isEmpty);
    await openEditor(tester, note);
    expect(find.byType(AtomicCheckbox), findsNothing);
    expect(find.byType(TextField), findsNWidgets(2));
  });

  testWidgets(
      'dialog Save removes whitespace blocks but preserves paragraph spacing',
      (tester) async {
    final note = Note(id: 'whitespace', body: 'First\n\n  Second  ');
    await openEditor(tester, note);
    await tester.enterText(field('note-body'), 'First\n\n  Second  ');
    await tester.tap(find.byTooltip('Add checklist line'));
    await tester.pumpAndSettle();
    await tester.enterText(field('note-item-1'), ' \t ');
    await tester.tap(find.byType(AtomicCheckbox));
    await tester.tap(find.byTooltip('Add text line'));
    await tester.pumpAndSettle();
    await tester.enterText(field('note-text-2'), '  ');
    await tester.tap(find.byTooltip('Back to notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(note.body, 'First\n\n  Second  ');
    expect(note.items, isEmpty);
  });

  testWidgets('editor_small_keyboard_large_text', (tester) async {
    final note = Note.create();
    await openEditor(
      tester,
      note,
      scale: 2,
      size: const Size(320, 640),
      keyboard: 260,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Done').hitTestable(), findsOneWidget);
    await tester.enterText(field('note-title'), 'A long title that wraps');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(note.title, 'A long title that wraps');
  });

  testWidgets('editor_unchanged_back', (tester) async {
    final note = Note(id: 'existing', title: 'Untouched', body: 'Keep');
    await openEditor(tester, note);
    await tester.tap(find.byTooltip('Back to notes'));
    await tester.pumpAndSettle();
    expect(find.text('Save your changes?'), findsNothing);
    expect(find.byType(NotesEditorPage), findsNothing);
  });

  testWidgets('editor_repeated_back_opens_one_prompt', (tester) async {
    final note = Note.create();
    await openEditor(tester, note);
    await tester.enterText(field('note-body'), 'A draft');
    // Deliver both commands before a new frame, as two queued back actions.
    final back = tester.widget<AtomicIconButton>(
      find.ancestor(
        of: find.byTooltip('Back to notes'),
        matching: find.byType(AtomicIconButton),
      ),
    );
    back.onPressed!();
    back.onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('Save your changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(NotesEditorPage), findsNothing);
    expect(note.isEmpty, isTrue);
  });
}
