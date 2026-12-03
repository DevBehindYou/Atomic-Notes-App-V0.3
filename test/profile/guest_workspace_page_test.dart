import 'dart:async';
import 'dart:io';

import 'package:atomic_notes/authentication/auth_pages/login_page.dart';
import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/profile/guest_profile_store.dart';
import 'package:atomic_notes/profile/guest_workspace_page.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/ui/controls/atomic_checkbox.dart';
import 'package:atomic_notes/ui/headers/page_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import '../notes_editor_page_test.dart' as editor show field;

/// Any attempt to open a network connection fails the test.
class _NoNetwork extends HttpOverrides {
  int attempts = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('Guest mode must not use the network');
  }
}

/// In-memory guest notes for most widget tests. The real store is covered
/// by the reset regression (driving Hive I/O with settleIo), the adapter test
/// and guest_profile_store_test.dart.
class _MemoryNotes implements GuestNotesPort {
  _MemoryNotes([List<Note> notes = const []])
      : _notes = {for (final n in notes) n.id: n.copy()};
  final Map<String, Note> _notes;

  /// Replaces the instant open, to delay or fail it.
  Future<void> Function()? openWith;

  /// Errors the next saves throw, in order.
  List<Object> failures = [];

  /// Runs before a save, to hold it in flight.
  Future<void> Function()? saveWith;

  /// Like a real ended session: reads throw too, until the next open.
  bool invalidated = false;
  int opens = 0;
  int writes = 0;

  @override
  Future<void> open() async {
    opens++;
    await openWith?.call();
    invalidated = false;
  }

  @override
  List<Note> notes() {
    if (invalidated) throw const GuestSessionStale();
    return [for (final n in _notes.values) n.copy()];
  }

  @override
  Future<void> save(Note note) async {
    await saveWith?.call();
    if (failures.isNotEmpty) {
      final failure = failures.removeAt(0);
      if (failure is GuestSessionStale) invalidated = true;
      throw failure;
    }
    writes++;
    _notes[note.id] = note.copy();
  }

  @override
  Future<void> remove(String id) async {
    writes++;
    _notes.remove(id);
  }
}

final _googleButton = find.byKey(const ValueKey('login-google-mark'));

void main() {
  late _NoNetwork network;

  setUp(() {
    network = _NoNetwork();
  });

  void phone(WidgetTester tester, {double width = 420}) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
    addTearDown(tester.view.reset);
  }

  // The test font is wider than real fonts; the existing login button row
  // needs a wider test view (unrelated to this change).
  void loginView(WidgetTester tester) => phone(tester, width: 800);

  Future<void> openWorkspace(WidgetTester tester, GuestNotesPort notes) async {
    HttpOverrides.global = network;
    addTearDown(() {
      HttpOverrides.global = null;
      expect(network.attempts, 0, reason: 'no network call in guest mode');
    });
    await tester
        .pumpWidget(MaterialApp(home: GuestWorkspacePage(notes: notes)));
    await tester.pumpAndSettle();
  }

  testWidgets('the Guest entry is off by default; Google start unchanged',
      (tester) async {
    loginView(tester);
    expect(GuestFeature.enabled, isFalse);
    await tester.pumpWidget(const MaterialApp(home: LoginPage()));
    expect(_googleButton, findsOneWidget);
    expect(find.byKey(const ValueKey('login-guest')), findsNothing);
  });

  testWidgets('with the gate on, the login page offers Guest entry',
      (tester) async {
    loginView(tester);
    await tester
        .pumpWidget(const MaterialApp(home: LoginPage(guestEntry: true)));
    expect(_googleButton, findsOneWidget);
    expect(find.text('Continue without an account'), findsOneWidget);
  });

  testWidgets('status is truthful: local only, not backed up, not synced',
      (tester) async {
    phone(tester);
    await openWorkspace(tester, _MemoryNotes());
    final status =
        tester.widget<Text>(find.byKey(const ValueKey('guest-status'))).data!;
    expect(status, contains('saved on this device only'));
    expect(status, contains('Not backed up and not synced'));
    expect(find.text('No notes yet'), findsOneWidget);
  });

  testWidgets('create, edit and search offline', (tester) async {
    phone(tester);
    final notes = _MemoryNotes();
    await openWorkspace(tester, notes);
    await tester.tap(find.byKey(const ValueKey('guest-new-note')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('note-title')), 'Groceries');
    await tester.enterText(editor.field('note-body'), 'Milk and eggs');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Groceries'), findsOneWidget);
    expect(notes.notes().single.body, 'Milk and eggs');

    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('note-title')), 'Groceries for Sunday');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Groceries for Sunday'), findsOneWidget);
    expect(notes.notes(), hasLength(1));

    await tester.enterText(find.byKey(const ValueKey('guest-search')), 'eggs');
    await tester.pump();
    expect(find.text('Groceries for Sunday'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('guest-search')), 'bread');
    await tester.pump();
    expect(find.text('Groceries for Sunday'), findsNothing);
  });

  testWidgets('a checklist item can be ticked and stays ticked',
      (tester) async {
    phone(tester);
    final notes = _MemoryNotes([
      Note(
          id: Note.create().id,
          kind: NoteKind.todo,
          title: 'Chores',
          items: [TodoItem(text: 'Sweep')]),
    ]);
    await openWorkspace(tester, notes);
    await tester.tap(find.text('Chores'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AtomicCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(notes.notes().single.items.single.done, isTrue);
  });

  FloatingActionButton newNote(WidgetTester tester) =>
      tester.widget<FloatingActionButton>(
          find.byKey(const ValueKey('guest-new-note')));

  Future<void> writeNote(WidgetTester tester, String title, String body) async {
    await tester.tap(find.byKey(const ValueKey('guest-new-note')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('note-title')), title);
    await tester.enterText(editor.field('note-body'), body);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  }

  String field(WidgetTester tester, String key) =>
      tester.widget<TextField>(editor.field(key)).controller!.text;

  testWidgets('nothing can be edited while the store is still opening',
      (tester) async {
    phone(tester);
    final opening = Completer<void>();
    final notes = _MemoryNotes()..openWith = (() => opening.future);
    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = null);
    await tester
        .pumpWidget(MaterialApp(home: GuestWorkspacePage(notes: notes)));
    await tester.pump();
    expect(newNote(tester).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('guest-new-note')));
    await tester.pump();
    expect(find.byKey(const ValueKey('note-title')), findsNothing);

    opening.complete();
    await tester.pumpAndSettle();
    expect(newNote(tester).onPressed, isNotNull);
    expect(find.byKey(const ValueKey('guest-status')), findsOneWidget);
  });

  testWidgets('a failed open keeps editing disabled and writes nothing',
      (tester) async {
    phone(tester);
    final notes = _MemoryNotes()
      ..openWith = (() async => throw StateError('cannot open'));
    await openWorkspace(tester, notes);
    expect(find.byKey(const ValueKey('guest-open-failed')), findsOneWidget);
    expect(newNote(tester).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('guest-new-note')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-title')), findsNothing);
    expect(notes.writes, 0);
  });

  testWidgets('a failed save keeps the draft until a retry stores it once',
      (tester) async {
    phone(tester);
    final notes = _MemoryNotes()..failures = [StateError('disk full')];
    await openWorkspace(tester, notes);
    await writeNote(tester, 'Groceries', 'Milk and eggs');

    expect(notes.notes(), isEmpty);
    expect(find.byKey(const ValueKey('guest-error')), findsOneWidget);
    expect(find.text('Unsaved note: Groceries'), findsOneWidget);
    expect(newNote(tester).onPressed, isNull,
        reason: 'the pending draft is resolved first');

    // The draft is recoverable in full, and saving it can fail again.
    notes.failures = [StateError('still full')];
    await tester.tap(find.byKey(const ValueKey('guest-pending-edit')));
    await tester.pumpAndSettle();
    expect(field(tester, 'note-title'), 'Groceries');
    expect(field(tester, 'note-body'), 'Milk and eggs');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(notes.notes(), isEmpty);
    expect(find.text('Unsaved note: Groceries'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('guest-pending-retry')));
    await tester.pumpAndSettle();
    expect(notes.notes().map((n) => (n.title, n.body)),
        [('Groceries', 'Milk and eggs')]);
    expect(find.byKey(const ValueKey('guest-pending')), findsNothing);
    expect(find.byKey(const ValueKey('guest-error')), findsNothing);
    expect(newNote(tester).onPressed, isNotNull);
  });

  testWidgets('a reset during save keeps the draft; retry reopens first',
      (tester) async {
    phone(tester);
    final notes = _MemoryNotes()..failures = [const GuestSessionStale()];
    await openWorkspace(tester, notes);
    await writeNote(tester, 'Plan', 'Call the plumber');

    expect(notes.writes, 0);
    expect(find.textContaining('was reset'), findsOneWidget);
    expect(find.text('Unsaved note: Plan'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('guest-pending-retry')));
    await tester.pumpAndSettle();
    expect(notes.opens, 2, reason: 'a stale session is reopened');
    expect(notes.notes().single.body, 'Call the plumber');
  });

  testWidgets('a pending draft is dropped only when discarded', (tester) async {
    phone(tester);
    final notes = _MemoryNotes()..failures = [StateError('disk full')];
    await openWorkspace(tester, notes);
    await writeNote(tester, 'Scratch', 'tmp');
    await tester.tap(find.byKey(const ValueKey('guest-pending-discard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('guest-pending')), findsNothing);
    expect(notes.notes(), isEmpty);
    expect(newNote(tester).onPressed, isNotNull);
  });

  test('the store adapter refuses use before open with a typed error', () {
    final port = GuestStoreNotes(GuestProfileStore());
    expect(port.notes, throwsA(isA<GuestNotesNotOpen>()));
    expect(() => port.save(Note.create()), throwsA(isA<GuestNotesNotOpen>()));
    expect(() => port.remove('x'), throwsA(isA<GuestNotesNotOpen>()));
  });

  test('the real store adapter keeps notes per profile generation', () async {
    final directory = await Directory.systemTemp.createTemp('atomic-guest-ui-');
    Hive.init(directory.path);
    addTearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });
    final store = GuestProfileStore();
    final port = GuestStoreNotes(store);
    await port.open();
    await port.save(Note(id: Note.create().id, title: 'Before'));
    expect(port.notes().map((n) => n.title), ['Before']);

    // A reset must never show earlier notes, and ends the old session.
    await store.reset(await store.open());
    final after = GuestStoreNotes(store);
    await after.open();
    expect(after.notes(), isEmpty);
    await expectLater(port.save(Note(id: Note.create().id, title: 'Late')),
        throwsA(isA<GuestSessionStale>()));

    // Restart: the current generation's notes survive.
    await after.save(Note(id: Note.create().id, title: 'Kept'));
    await store.close();
    await Hive.close();
    Hive.init(directory.path);
    final reopened = GuestStoreNotes(GuestProfileStore());
    await reopened.open();
    expect(reopened.notes().map((n) => n.title), ['Kept']);
  });

  /// Lets real Hive I/O started from widget code finish: the event loop runs
  /// in real time, then the test clock delivers the callbacks.
  Future<void> settleIo(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'real store I/O finished');
  }

  testWidgets(
      'a real store reset during save keeps the draft, renders recovery and '
      'retry saves into the current generation', (tester) async {
    phone(tester);
    final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('atomic-guest-reset-')))!;
    Hive.init(directory.path);
    final store = GuestProfileStore();
    final port = GuestStoreNotes(store);
    await tester.pumpWidget(MaterialApp(home: GuestWorkspacePage(notes: port)));
    await settleIo(tester, () => newNote(tester).onPressed != null);

    // Another part of the app resets the guest workspace: this page's
    // session ends, and real reads and writes through it now throw.
    // Hive I/O stays in the widget test's zone, driven by [settleIo].
    var reset = false;
    unawaited(store.open().then(store.reset).then((_) => reset = true));
    await settleIo(tester, () => reset);
    expect(port.notes, throwsA(isA<GuestSessionStale>()));

    await writeNote(tester, 'Plan', 'Call the plumber');
    expect(tester.takeException(), isNull,
        reason: 'the page never reads the ended session while rebuilding');
    expect(find.textContaining('was reset'), findsOneWidget);
    expect(find.text('Unsaved note: Plan'), findsOneWidget);
    expect(newNote(tester).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('guest-pending-retry')));
    await settleIo(tester,
        () => find.byKey(const ValueKey('guest-pending')).evaluate().isEmpty);
    expect(tester.takeException(), isNull);
    List<Note>? current;
    unawaited(store.open().then((session) => current = store.notes(session)));
    await settleIo(tester, () => current != null);
    expect(
        current!.map((n) => (n.title, n.body)), [('Plan', 'Call the plumber')]);
    expect(find.text('Plan'), findsOneWidget);

    var closed = false;
    unawaited(
        store.close().then((_) => Hive.close()).then((_) => closed = true));
    await settleIo(tester, () => closed);
    await tester.runAsync(() => directory.delete(recursive: true));
  });

  testWidgets('if reopening fails the pending draft stays reachable',
      (tester) async {
    phone(tester);
    final notes = _MemoryNotes()..failures = [const GuestSessionStale()];
    await openWorkspace(tester, notes);
    await writeNote(tester, 'Keep', 'Do not lose this');
    expect(tester.takeException(), isNull);

    notes.openWith = () async => throw StateError('cannot reopen');
    await tester.tap(find.byKey(const ValueKey('guest-pending-retry')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(notes.opens, 2);
    expect(find.byKey(const ValueKey('guest-open-failed')), findsOneWidget);
    expect(find.text('Unsaved note: Keep'), findsOneWidget);
    expect(newNote(tester).onPressed, isNull);

    // The draft is still readable in full.
    await tester.tap(find.byKey(const ValueKey('guest-pending-edit')));
    await tester.pumpAndSettle();
    expect(field(tester, 'note-body'), 'Do not lose this');
  });

  Future<void> openPushed(WidgetTester tester, _MemoryNotes notes) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) => GuestWorkspacePage(notes: notes))),
            child: const Text('Open guest'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open guest'));
    await tester.pumpAndSettle();
  }

  testWidgets('Back never drops a pending draft without a choice',
      (tester) async {
    phone(tester);
    final notes = _MemoryNotes()..failures = [StateError('disk full')];
    await openPushed(tester, notes);
    await writeNote(tester, 'Draft', 'Unsaved words');
    expect(find.text('Unsaved note: Draft'), findsOneWidget);

    // System Back asks first; keeping the note stays on the page.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Unsaved note'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guest-leave-keep')));
    await tester.pumpAndSettle();
    expect(find.text('Unsaved note: Draft'), findsOneWidget);
    expect(find.text('Open guest'), findsNothing);

    // The accessible header Back control asks too; only an explicit discard leaves.
    expect(find.bySemanticsLabel('Back'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('guest-leave-discard')));
    await tester.pumpAndSettle();
    expect(find.text('Open guest'), findsOneWidget);
    expect(notes.notes(), isEmpty);

    // Re-entering shows the workspace with nothing pending.
    await tester.tap(find.text('Open guest'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('guest-pending')), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Open guest'), findsOneWidget,
        reason: 'with nothing pending, Back leaves at once');
  });

  testWidgets('Back is held while a save is in flight', (tester) async {
    phone(tester);
    final hold = Completer<void>();
    final notes = _MemoryNotes()..saveWith = (() => hold.future);
    await openPushed(tester, notes);
    await writeNote(tester, 'Slow', 'Saving');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(GuestWorkspacePage), findsOneWidget);
    hold.complete();
    await tester.pumpAndSettle();
    expect(notes.notes().single.title, 'Slow');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Open guest'), findsOneWidget);
  });

  testWidgets('a save finishing after the page is gone is harmless',
      (tester) async {
    phone(tester);
    final hold = Completer<void>();
    final notes = _MemoryNotes()
      ..failures = [StateError('disk full')]
      ..saveWith = (() => hold.future);
    await openWorkspace(tester, notes);
    await writeNote(tester, 'Late', 'Body');
    await tester.pumpWidget(const SizedBox());
    hold.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'header shows accessible title and Back button with 48 dp target, '
      'clears status bar, and exits cleanly via keyboard when no draft is pending',
      (tester) async {
    phone(tester);
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPadding);
    final handle = tester.ensureSemantics();
    try {
      await openPushed(tester, _MemoryNotes());
      expect(find.byType(AtomicPageHeader), findsOneWidget);
      expect(find.byIcon(AtomicIcons.arrowLeft), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);

      final backSemantics = tester.getSemantics(find.bySemanticsLabel('Back'));
      final backData = backSemantics.getSemanticsData();
      expect(backData.flagsCollection.isButton, isTrue);
      expect(backData.hasAction(SemanticsAction.tap), isTrue);

      final backSize = tester.getSize(find.bySemanticsLabel('Back'));
      expect(backSize.width, greaterThanOrEqualTo(48));
      expect(backSize.height, greaterThanOrEqualTo(48));

      final titleRect = tester.getRect(find.text('Guest notes'));
      expect(titleRect.top, greaterThanOrEqualTo(24));
      final titleData =
          tester.getSemantics(find.text('Guest notes')).getSemanticsData();
      expect(titleData.flagsCollection.isHeader, isTrue);

      // Keyboard activation on the focused Back control pops a clean page.
      Focus.of(tester.element(find.byIcon(AtomicIcons.arrowLeft)))
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Open guest'), findsOneWidget);
      expect(find.byType(GuestWorkspacePage), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      handle.dispose();
    }
  });

  testWidgets(
      'canceling header Back keeps pending draft actions (retry, edit, discard)',
      (tester) async {
    phone(tester);
    final notes = _MemoryNotes()..failures = [StateError('disk full')];
    await openPushed(tester, notes);
    await writeNote(tester, 'Kept', 'Body v1');

    // Keyboard-activated Back is blocked and asks to keep or discard.
    Focus.of(tester.element(find.byIcon(AtomicIcons.arrowLeft))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('Unsaved note'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guest-leave-keep')));
    await tester.pumpAndSettle();

    // Keeping stays on the workspace and preserves Edit / Retry / Discard.
    expect(find.byType(GuestWorkspacePage), findsOneWidget);
    expect(find.byKey(const ValueKey('guest-pending-retry')), findsOneWidget);
    expect(find.byKey(const ValueKey('guest-pending-edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('guest-pending-discard')), findsOneWidget);

    // Edit preserves the draft; retry stores it and allows clean Back exit.
    notes.failures = [StateError('still full')];
    await tester.tap(find.byKey(const ValueKey('guest-pending-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('note-title')), 'Kept v2');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Unsaved note: Kept v2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('guest-pending-retry')));
    await tester.pumpAndSettle();
    expect(notes.notes().single.title, 'Kept v2');
    expect(find.byKey(const ValueKey('guest-pending')), findsNothing);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Open guest'), findsOneWidget);
  });

  testWidgets(
      'optional Login guestEntry route pushes Guest with new header and Back '
      'returns while default builds keep Guest off', (tester) async {
    expect(GuestFeature.enabled, isFalse);
    expect(const LoginPage().guestEntry, isFalse);

    loginView(tester);
    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = null);
    final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('atomic-guest-login-')))!;
    Hive.init(directory.path);

    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: AtomicTheme.light,
          home: const LoginPage(guestEntry: true),
        ),
      );
      await tester.pumpAndSettle();
      final guestEntryButton = find.byKey(const ValueKey('login-guest'));
      expect(guestEntryButton, findsOneWidget);

      await tester.tap(guestEntryButton);
      await tester.pump();
      await settleIo(
          tester,
          () =>
              find.byType(GuestWorkspacePage).evaluate().isNotEmpty &&
              newNote(tester).onPressed != null);
      await tester.pumpAndSettle();

      expect(find.byType(GuestWorkspacePage), findsOneWidget);
      expect(find.byType(AtomicPageHeader), findsOneWidget);
      expect(find.text('Guest notes'), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.bySemanticsLabel('Back'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(GuestWorkspacePage), findsNothing);
      expect(_googleButton, findsOneWidget);
      expect(guestEntryButton, findsOneWidget);
      expect(network.attempts, 0, reason: 'no network call on Login -> Guest');
    } finally {
      var closed = false;
      unawaited(Hive.close().then((_) => closed = true));
      await settleIo(tester, () => closed);
      await tester.runAsync(() async {
        if (directory.existsSync()) {
          await directory.delete(recursive: true);
        }
      });
    }
  });

  group('Guest header layout across palettes at 320 dp and 2.0 text', () {
    for (final MapEntry(key: name, value: theme) in {
      'light': AtomicTheme.light,
      'dark': AtomicTheme.dark,
    }.entries) {
      for (final direction in TextDirection.values) {
        testWidgets('$name (${direction.name}) fits cleanly and clears padding',
            (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 640);
          tester.view.padding = const FakeViewPadding(top: 24);
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          HttpOverrides.global = network;
          addTearDown(() => HttpOverrides.global = null);

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) =>
                  Directionality(textDirection: direction, child: child!),
              home: GuestWorkspacePage(notes: _MemoryNotes()),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(AtomicPageHeader), findsOneWidget);
          final titleFinder = find.descendant(
              of: find.byType(AtomicPageHeader),
              matching: find.text('Guest notes'));
          expect(titleFinder, findsOneWidget);
          final titleWidget = tester.widget<Text>(titleFinder);
          final colors = theme.extension<AtomicColors>()!;
          expect(titleWidget.style?.color, colors.textPrimary);

          final backFinder = find.byTooltip('Back');
          expect(backFinder.hitTestable(), findsOneWidget);
          final backRect = tester.getRect(backFinder);
          expect(backRect.top, greaterThanOrEqualTo(24));
          expect(backRect.right, lessThanOrEqualTo(320));
          expect(tester.getRect(titleFinder).right, lessThanOrEqualTo(320));

          final arrow = _inspectHeaderBackArrow(tester);
          expect(arrow.color, colors.textPrimary);
          if (direction == TextDirection.rtl) {
            expect(arrow.icon, AtomicIcons.arrowRight);
            expect(arrow.centerX, greaterThan(160));
            expect(arrow.effectiveLeftAxis, lessThan(0));
          } else {
            expect(arrow.icon, AtomicIcons.arrowLeft);
            expect(arrow.centerX, lessThan(160));
            expect(arrow.effectiveLeftAxis, greaterThan(0));
          }
        });
      }
    }
  });

  testWidgets(
      'Back arrow points left in LTR and right in RTL, moves to trailing edge, '
      'and exits cleanly in RTL', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);

    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = null);

    final axes = <TextDirection, double>{};
    final centers = <TextDirection, double>{};
    for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(direction),
          theme: AtomicTheme.light,
          builder: (context, child) =>
              Directionality(textDirection: direction, child: child!),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GuestWorkspacePage(notes: _MemoryNotes()),
                    ),
                  ),
                  child: const Text('Open guest'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open guest'));
      await tester.pumpAndSettle();

      final arrow = _inspectHeaderBackArrow(tester);
      axes[direction] = arrow.effectiveLeftAxis;
      centers[direction] = arrow.centerX;

      final backSize = tester.getSize(find.bySemanticsLabel('Back'));
      expect(backSize.width, greaterThanOrEqualTo(48));
      expect(backSize.height, greaterThanOrEqualTo(48));
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Open guest'), findsOneWidget);
      expect(find.byType(GuestWorkspacePage), findsNothing);
    }

    expect(centers[TextDirection.ltr]!, lessThan(160));
    expect(centers[TextDirection.rtl]!, greaterThan(160));
    expect(axes[TextDirection.ltr]!, greaterThan(0));
    expect(axes[TextDirection.rtl]!, lessThan(0));
  });
}

({IconData icon, Color? color, double centerX, double effectiveLeftAxis})
    _inspectHeaderBackArrow(WidgetTester tester) {
  final glyph = find.descendant(
      of: find.byType(AtomicPageHeader), matching: find.byType(Icon));
  expect(glyph, findsOneWidget);
  final iconWidget = tester.widget<Icon>(glyph);
  final icon = iconWidget.icon!;
  expect([Icons.arrow_back, AtomicIcons.arrowLeft, AtomicIcons.arrowRight],
      contains(icon));
  final paint = tester.renderObject<RenderBox>(
      find.descendant(of: glyph, matching: find.byType(RichText)));
  final paintAxis = paint.localToGlobal(const Offset(1, 0)).dx -
      paint.localToGlobal(Offset.zero).dx;
  return (
    icon: icon,
    color: iconWidget.color,
    centerX: tester.getCenter(glyph).dx,
    effectiveLeftAxis: (icon == AtomicIcons.arrowRight ? -1 : 1) * paintAxis,
  );
}
