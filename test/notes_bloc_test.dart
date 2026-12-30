// The notes state: what the screens show, and when it changes. The store is a fake in memory,
// so these need neither Hive nor the network.

import 'dart:async';

import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/database/notes_source.dart';
import 'package:atomic_notes/state/notes/notes_bloc.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_notes_source.dart';

NotesBloc _bloc(
  FakeNotesSource source, {
  bool syncOn = true,
  bool online = true,
}) =>
    NotesBloc(
      source: source,
      isSyncEnabled: () => syncOn,
      isOnline: () async => online,
    );

FakeNotesSource _source() => FakeNotesSource(notes: [
      syncedNote('a',
          title: 'Groceries',
          kind: NoteKind.todo,
          items: [TodoItem(text: 'milk'), TodoItem(text: 'bread')],
          createdAt: DateTime.utc(2026, 9, 3)),
      syncedNote('b',
          title: 'Ideas',
          body: 'Build a Rocket',
          createdAt: DateTime.utc(2026, 9, 2)),
      syncedNote('c', title: 'Trip', createdAt: DateTime.utc(2026, 9, 1)),
    ]);

List<String> _ids(NotesState s) => s.notes.map((n) => n.id).toList();

class _CountingSource extends FakeNotesSource {
  _CountingSource()
      : super(notes: [
          for (var i = 0; i < 100; i++)
            syncedNote('n$i',
                title: 'Index $i',
                createdAt: DateTime.utc(2026, 9, 1 + i ~/ 40),
                kind: i.isEven ? NoteKind.todo : NoteKind.text),
        ]);

  int reads = 0;

  @override
  List<Note> visible({
    NoteFilter? filter,
    NoteTypeFilter type = NoteTypeFilter.all,
    NoteSort sort = NoteSort.newest,
    String? tag,
  }) {
    reads++;
    return super.visible(filter: filter, type: type, sort: sort, tag: tag);
  }
}

void main() {
  test('Home reuses the three count lists without changing ties or search',
      () async {
    final reference = _CountingSource();
    final source = _CountingSource();
    final bloc = NotesBloc(
        source: source,
        isSyncEnabled: () => false,
        isOnline: () async => false);
    addTearDown(bloc.close);
    void check(NoteTypeFilter type,
        {String query = '', NoteSort sort = NoteSort.newest}) {
      final expected = reference
          .visible(type: type, sort: sort)
          .where((note) => note.title.contains(query));
      expect(bloc.state.notes.map((n) => n.id), expected.map((n) => n.id));
      expect(bloc.state.typeCounts, {
        NoteTypeFilter.all: 100,
        NoteTypeFilter.notes: 50,
        NoteTypeFilter.todos: 50,
      });
      if (sort == NoteSort.newest) expect(source.reads, 3);
      source.reads = 0;
    }

    check(NoteTypeFilter.all);
    for (final type in [NoteTypeFilter.notes, NoteTypeFilter.todos]) {
      final changed = bloc.stream.firstWhere((s) => s.type == type);
      bloc.add(NotesTypeFilterChanged(type));
      await changed;
      check(type);
    }
    final searched = bloc.stream.firstWhere((s) => s.query == 'Index 2');
    bloc.add(const NotesQueryChanged('Index 2'));
    await searched;
    check(NoteTypeFilter.todos, query: 'Index 2');
    final sorted = bloc.stream.firstWhere((s) => s.sort == NoteSort.oldest);
    bloc.add(const NotesSortChanged(NoteSort.oldest));
    await sorted;
    check(NoteTypeFilter.todos, query: 'Index 2', sort: NoteSort.oldest);
  });

  group('what is shown', () {
    test('clearing a source cooldown emits an open window without losing view state', () async {
      final deadline = DateTime.utc(2030, 1, 1);
      final source = _source()..nextAutoSyncAt = deadline;
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      final queried = bloc.stream.firstWhere((s) => s.query == 'Trip');
      bloc.add(const NotesQueryChanged('Trip'));
      await queried;
      final selected = bloc.stream.firstWhere((s) => s.selected.contains('c'));
      bloc.add(const NoteSelectionToggled('c'));
      await selected;
      expect(bloc.state.nextAutoSyncAt, deadline);

      final states = <NotesState>[];
      final subscription = bloc.stream.listen(states.add);
      addTearDown(subscription.cancel);
      source.changeBehindTheScenes(() => source.nextAutoSyncAt = null);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.nextAutoSyncAt, isNull);
      expect(states, hasLength(1));
      expect(bloc.state.query, 'Trip');
      expect(bloc.state.selected, {'c'});
      expect(_ids(bloc.state), ['c']);

      source.poke();
      await Future<void>.delayed(Duration.zero);
      expect(states, hasLength(1), reason: 'unchanged open window must not rebuild');
      final replacement = deadline.add(const Duration(hours: 1));
      source.changeBehindTheScenes(() => source.nextAutoSyncAt = replacement);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.nextAutoSyncAt, replacement);
      expect(states, hasLength(2));
    });

    test('starts from the store: newest first, with the counts', () {
      final bloc = _bloc(_source());
      addTearDown(bloc.close);
      expect(_ids(bloc.state), ['a', 'b', 'c']);
      expect(bloc.state.count, 3);
      expect(bloc.state.limit, 30);
      expect(bloc.state.pending, 0);
      expect(bloc.state.usageLabel, '3 / 30');
      expect(bloc.state.isAtLimit, isFalse);
    });

    blocTest<NotesBloc, NotesState>(
      'the oldest filter reverses the order',
      build: () => _bloc(_source()),
      act: (bloc) => bloc.add(const NotesFilterChanged(NoteFilter.oldest)),
      expect: () => [
        isA<NotesState>()
            .having((s) => s.filter, 'filter', NoteFilter.oldest)
            .having(_ids, 'ids', ['c', 'b', 'a']),
      ],
    );

    blocTest<NotesBloc, NotesState>(
      'the to-dos filter keeps only checklists',
      build: () => _bloc(_source()),
      act: (bloc) => bloc.add(const NotesFilterChanged(NoteFilter.todos)),
      expect: () => [
        isA<NotesState>()
            .having(_ids, 'ids', ['a'])
            .having((s) => s.narrowed, 'narrowed', isTrue),
      ],
    );

    blocTest<NotesBloc, NotesState>(
      'the notes filter keeps only text notes',
      build: () => _bloc(_source()),
      act: (bloc) => bloc.add(const NotesFilterChanged(NoteFilter.notes)),
      expect: () => [
        isA<NotesState>().having(_ids, 'ids', ['b', 'c']),
      ],
    );

    blocTest<NotesBloc, NotesState>(
      'search looks in the title, the body and the checklist items, without caring about case',
      build: () => _bloc(_source()),
      act: (bloc) async {
        bloc.add(const NotesQueryChanged('ROCKET')); // body
        await Future<void>.delayed(Duration.zero);
        bloc.add(const NotesQueryChanged('milk')); // item
        await Future<void>.delayed(Duration.zero);
        bloc.add(const NotesQueryChanged('trip')); // title
      },
      expect: () => [
        isA<NotesState>().having(_ids, 'body match', ['b']),
        isA<NotesState>().having(_ids, 'item match', ['a']),
        isA<NotesState>().having(_ids, 'title match', ['c']),
      ],
    );

    blocTest<NotesBloc, NotesState>(
      'a search that matches nothing leaves an empty, narrowed list',
      build: () => _bloc(_source()),
      act: (bloc) => bloc.add(const NotesQueryChanged('zebra')),
      expect: () => [
        isA<NotesState>()
            .having((s) => s.notes, 'notes', isEmpty)
            .having((s) => s.narrowed, 'narrowed', isTrue),
      ],
    );

    test('the limit and the counts follow the store', () async {
      final source = FakeNotesSource(notes: _source().all, limit: 3);
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      expect(bloc.state.isAtLimit, isTrue);

      source.changeBehindTheScenes(() => source.limit = 30);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.limit, 30);
      expect(bloc.state.isAtLimit, isFalse);
      expect(bloc.state.usageLabel, '3 / 30');
    });
  });

  group('when the screen rebuilds', () {
    test('a poke without a change emits no state', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      final seen = <NotesState>[];
      final sub = bloc.stream.listen(seen.add);
      addTearDown(sub.cancel);

      source.poke();
      source.poke();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen, isEmpty);
    });

    test('an edit is one new state, with the note waiting to sync', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      final seen = <NotesState>[];
      final sub = bloc.stream.listen(seen.add);
      addTearDown(sub.cancel);
      final before = bloc.state.signature;

      final note = source.byId('c')!..title = 'Trip to the sea';
      bloc.add(NoteSaved(note));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen, hasLength(1));
      expect(seen.single.pending, 1);
      expect(seen.single.signature, isNot(before));
    });

    test('ticking a checklist row saves the note once', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      final note = source.byId('a')!;

      bloc.add(NoteItemToggled(note, 1));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(note.items[1].done, isTrue);
      expect(note.items[0].done, isFalse);
      expect(source.saveCalls, 1);
      expect(bloc.state.pending, 1);
    });
  });

  group('selection', () {
    blocTest<NotesBloc, NotesState>(
      'a long press selects, a second one on the same note unselects',
      build: () => _bloc(_source()),
      act: (bloc) async {
        bloc.add(const NoteSelectionToggled('a'));
        await Future<void>.delayed(Duration.zero);
        bloc.add(const NoteSelectionToggled('a'));
      },
      expect: () => [
        isA<NotesState>()
            .having((s) => s.selected, 'selected', {'a'})
            .having((s) => s.selecting, 'selecting', isTrue),
        isA<NotesState>().having((s) => s.selecting, 'selecting', isFalse),
      ],
    );

    blocTest<NotesBloc, NotesState>(
      '"all" selects everything on view, and a second "all" clears it',
      build: () => _bloc(_source()),
      act: (bloc) async {
        bloc.add(const NoteSelectionAllToggled());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const NoteSelectionAllToggled());
      },
      expect: () => [
        isA<NotesState>().having((s) => s.selected, 'selected', {'a', 'b', 'c'}),
        isA<NotesState>().having((s) => s.selected, 'selected', isEmpty),
      ],
    );

    blocTest<NotesBloc, NotesState>(
      '"all" only takes what the search shows',
      build: () => _bloc(_source()),
      act: (bloc) async {
        bloc.add(const NotesQueryChanged('o')); // Groceries, Ideas' body, not Trip
        await Future<void>.delayed(Duration.zero);
        bloc.add(const NoteSelectionAllToggled());
      },
      verify: (bloc) {
        final shown = bloc.state.notes.map((n) => n.id).toSet();
        expect(bloc.state.selected, shown);
        expect(shown, isNot(contains('c')));
      },
    );

    blocTest<NotesBloc, NotesState>(
      'cancel clears the selection',
      build: () => _bloc(_source()),
      seed: () => const NotesState(selected: {'a', 'b'}),
      act: (bloc) => bloc.add(const NoteSelectionCleared()),
      expect: () => [
        isA<NotesState>().having((s) => s.selected, 'selected', isEmpty),
      ],
    );

    test('a note deleted behind the screen leaves the selection', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      bloc.add(const NoteSelectionToggled('a'));
      bloc.add(const NoteSelectionToggled('b'));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.selected, {'a', 'b'});

      source.changeBehindTheScenes(() => source.byId('a')!.deleted = true);
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.selected, {'b'});
      expect(_ids(bloc.state), ['b', 'c']);
    });

    test('deleting the selection moves the notes to the bin and says how many', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      bloc.add(const NoteSelectionToggled('a'));
      bloc.add(const NoteSelectionToggled('b'));
      await Future<void>.delayed(Duration.zero);

      bloc.add(const NotesDeleteSelected());
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(source.deletedIds, unorderedEquals(['a', 'b']));
      expect(bloc.state.selecting, isFalse);
      expect(_ids(bloc.state), ['c']);
      expect(bloc.state.notice?.text, '2 notes moved to the Recycle Bin');
      expect(bloc.state.notice?.fromSync, isFalse);
    });

    test('one deleted note is worded in the singular', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      bloc.add(const NoteSelectionToggled('c'));
      await Future<void>.delayed(Duration.zero);

      bloc.add(const NotesDeleteSelected());
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.notice?.text, 'Note moved to the Recycle Bin');
    });

    test('opening the screen afresh resets the filter, the search and the selection', () async {
      final bloc = _bloc(_source());
      addTearDown(bloc.close);
      bloc.add(const NotesFilterChanged(NoteFilter.todos));
      bloc.add(const NotesQueryChanged('milk'));
      bloc.add(const NoteSelectionToggled('a'));
      await Future<void>.delayed(Duration.zero);

      bloc.add(const NotesViewReset());
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.filter, NoteFilter.newest);
      expect(bloc.state.query, isEmpty);
      expect(bloc.state.selecting, isFalse);
      expect(_ids(bloc.state), ['a', 'b', 'c']);
    });
  });

  group('the sync button', () {
    test('R19 starts busy when automatic sync already runs', () {
      final source = _source()..isSyncing = true;
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      expect(bloc.state.syncing, isTrue);
      expect(bloc.state.notice, isNull);
    });

    test('R19 automatic activity reaches state without losing the view or starting another sync', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      bloc.add(const NotesQueryChanged('Trip'));
      bloc.add(const NoteSelectionToggled('c'));
      await Future<void>.delayed(Duration.zero);
      final states = <NotesState>[];
      final subscription = bloc.stream.listen(states.add);
      addTearDown(subscription.cancel);
      source.changeBehindTheScenes(() => source.isSyncing = true);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.syncing, isTrue);
      expect(bloc.state.query, 'Trip');
      expect(bloc.state.selected, {'c'});
      source.poke();
      await Future<void>.delayed(Duration.zero);
      expect(states, hasLength(1));
      bloc.add(const NotesSyncRequested(instant: true));
      await Future<void>.delayed(Duration.zero);
      expect(source.syncCalls, 0);
      source.changeBehindTheScenes(() => source.isSyncing = false);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.syncing, isFalse);
      expect(states, hasLength(2));
      expect(bloc.state.notice, isNull, reason: 'automatic activity is not a manual billing notice');
    });

    test('R19 source and view changes do not clear a manual connectivity check', () async {
      final source = _source();
      final online = Completer<bool>();
      final bloc = NotesBloc(source: source, isSyncEnabled: () => true,
        isOnline: () => online.future);
      addTearDown(bloc.close);
      bloc.add(const NotesSyncRequested(instant: true));
      await Future<void>.delayed(Duration.zero);
      source.poke();
      bloc.add(const NotesQueryChanged('Trip'));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.syncing, isTrue);
      expect(source.syncCalls, 0);
      online.complete(false);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.syncing, isFalse);
      expect(bloc.state.notice?.text, 'No Internet Connection!');
    });

    Future<NotesState> press(
      FakeNotesSource source, {
      bool syncOn = true,
      bool online = true,
      bool instant = true,
    }) async {
      final bloc = _bloc(source, syncOn: syncOn, online: online);
      addTearDown(bloc.close);
      bloc.add(NotesSyncRequested(instant: instant));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return bloc.state;
    }

    test('with cloud sync off it says so and does not sync', () async {
      final source = _source();
      final state = await press(source, syncOn: false);
      expect(state.notice?.text, 'Cloud Sync is Off');
      expect(state.notice?.millis, 1000);
      expect(state.notice?.fromSync, isTrue);
      expect(state.syncing, isFalse);
      expect(source.syncCalls, 0);
    });

    test('offline it says so and does not sync', () async {
      final source = _source();
      final state = await press(source, online: false);
      expect(state.notice?.text, 'No Internet Connection!');
      expect(state.syncing, isFalse);
      expect(source.syncCalls, 0);
    });

    test('R8 successful upload confirms completion without guessing a debit', () async {
      final source = _source();
      source.byId('c')!.touch();
      final state = await press(source);
      expect(source.syncCalls, 1);
      expect(source.lastSyncInstant, isTrue);
      expect(state.notice?.text, 'Sync complete.');
      expect(state.notice?.millis, 1600);
      expect(state.pending, 0);
      expect(state.syncing, isFalse);
    });

    test('R8 receive-only completion does not claim no remote changes arrived', () async {
      final state = await press(_source());
      expect(state.notice?.text, 'Sync complete.');
    });

    test('R8 failure keeps the reason the store gave', () async {
      final source = _source()
        ..syncResult = false
        ..lastError = 'Not enough Atomic Energy for this sync.';
      final state = await press(source);
      expect(state.notice?.text, 'Not enough Atomic Energy for this sync.');
      expect(state.notice?.millis, 3000);
    });

    test('R8 incomplete sync does not claim every change is device-only', () async {
      final state = await press(_source()..syncResult = false);
      expect(state.notice?.text,
          'Sync did not finish. Your notes are saved on this device.');
    });

    test('R8 standard sync confirmation does not claim an instant charge', () async {
      final source = _source();
      source.byId('c')!.touch();
      final state = await press(source, instant: false);
      expect(source.lastSyncInstant, isFalse);
      expect(state.notice?.text, 'Sync complete.');
    });

    test('the button shows its spinner from the press until the sync ends', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      final spinner = <bool>[];
      final sub = bloc.stream.map((s) => s.syncing).listen(spinner.add);
      addTearDown(sub.cancel);

      bloc.add(const NotesSyncRequested(instant: true));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(spinner.first, isTrue);
      expect(spinner.last, isFalse);
    });

    test('a second press while syncing does nothing', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);

      bloc.add(const NotesSyncRequested(instant: true));
      bloc.add(const NotesSyncRequested(instant: true));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(source.syncCalls, 1);
    });

    test('two identical answers are two notices, so both are shown', () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);

      bloc.add(const NotesSyncRequested(instant: true));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final first = bloc.state.notice;
      bloc.add(const NotesSyncRequested(instant: true));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(bloc.state.notice?.text, first?.text);
      expect(bloc.state.notice, isNot(first));
    });
  });

  test('a closed bloc stops listening to the store', () async {
    final source = _source();
    final bloc = _bloc(source);
    await bloc.close();
    // Would throw if the closed bloc still added events.
    source.poke();
    await Future<void>.delayed(Duration.zero);
    expect(bloc.isClosed, isTrue);
  });

  group('save acknowledgement (S1)', () {
    Future<NoteSaveResult> acknowledged(NotesBloc bloc, Note note,
        {NoteEditorContext? context}) {
      final ack = NoteSaveAck();
      bloc.add(NoteSaved(note,
          ack: ack, context: context ?? bloc.captureEditorContext()));
      return ack.result;
    }

    test('a confirmed write is a success', () async {
      final source = _HeldSource();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      expect(await acknowledged(bloc, Note(id: 'new', title: 'Stored')),
          isA<NoteSaveSucceeded>());
      expect(source.byId('new')!.title, 'Stored');
    });

    test('a retired write is reported as retired, never as a success',
        () async {
      final source = _HeldSource()..retire = NoteSaveRetirement.replaced;
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      final result = await acknowledged(bloc, Note(id: 'new'));
      expect(result, isA<NoteSaveRetired>());
      expect((result as NoteSaveRetired).reason, NoteSaveRetirement.replaced);
    });

    test('a failed acknowledged save reports, never rethrows', () async {
      final source = _HeldSource()..failure = Exception('synthetic');
      final escaped = <Object>[];
      late NotesBloc bloc;
      runZonedGuarded(() => bloc = _bloc(source), (e, _) => escaped.add(e));
      addTearDown(() => bloc.close());
      final result = await acknowledged(bloc, Note(id: 'new', title: 'Lost?'));
      expect(result, isA<NoteSaveFailed>());
      expect((result as NoteSaveFailed).error, same(source.failure));
      await Future<void>.delayed(Duration.zero);
      expect(escaped, isEmpty);
      expect(source.byId('new'), isNull);
    });

    test('an acknowledgement without an editor context saves nothing',
        () async {
      final source = _HeldSource()..contextAvailable = false;
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      expect(bloc.captureEditorContext(), isNull);
      expect(await acknowledged(bloc, Note(id: 'new')), isA<NoteSaveRejected>());
      expect(source.attempts, 0);
    });

    test('a store that cannot acknowledge saves rejects acknowledgements',
        () async {
      final source = _source();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      expect(bloc.supportsOwnedSave, isFalse);
      final ack = NoteSaveAck();
      bloc.add(NoteSaved(Note(id: 'new'), ack: ack));
      expect(await ack.result, isA<NoteSaveRejected>());
      expect(source.byId('new'), isNull, reason: 'no success inferred');
    });

    test('a save without an acknowledgement still rethrows', () async {
      final source = _HeldSource()..failure = Exception('synthetic');
      final escaped = <Object>[];
      late NotesBloc bloc;
      runZonedGuarded(() => bloc = _bloc(source), (e, _) => escaped.add(e));
      addTearDown(() => bloc.close());
      bloc.add(NoteSaved(Note(id: 'new')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(escaped, [same(source.failure)]);
    });

    test('closing the bloc mid-save still delivers the real outcome',
        () async {
      final source = _HeldSource()..gate = Completer<void>();
      final bloc = _bloc(source);
      final result = acknowledged(bloc, Note(id: 'new', title: 'Stored'));
      await Future<void>.delayed(Duration.zero);
      final closing = bloc.close();
      source.gate!.complete();
      expect(await result, isA<NoteSaveSucceeded>());
      await closing;
      expect(source.byId('new')!.title, 'Stored');
    });

    test('each acknowledgement answers only its own attempt', () async {
      final source = _HeldSource()..gate = Completer<void>();
      final bloc = _bloc(source);
      addTearDown(bloc.close);
      final first = acknowledged(bloc, Note(id: 'a1', title: 'One'));
      await Future<void>.delayed(Duration.zero);
      source
        ..gate = null
        ..failure = Exception('second fails');
      final second = acknowledged(bloc, Note(id: 'a2', title: 'Two'));
      expect(await second, isA<NoteSaveFailed>());
      source.failure = null;
      // The first attempt's held save is released only now.
      source.release();
      expect(await first, isA<NoteSaveSucceeded>());
    });
  });
}

class _Context implements NoteEditorContext {}

/// A store that acknowledges editor saves, whose save can be held open,
/// made to fail or retired.
class _HeldSource extends FakeNotesSource implements EditorNoteSaveSource {
  Completer<void>? gate;
  final _held = <Completer<void>>[];
  Object? failure;
  NoteSaveRetirement? retire;
  bool contextAvailable = true;
  int attempts = 0;
  final _context = _Context();

  /// Lets every held save continue.
  void release() {
    for (final held in _held) {
      held.complete();
    }
    _held.clear();
  }

  @override
  NoteEditorContext? captureEditorContext() =>
      contextAvailable ? _context : null;

  @override
  Future<void> save(Note note) async {
    attempts++;
    final error = failure;
    final wait = gate;
    if (wait != null) {
      final held = Completer<void>();
      _held.add(held);
      await Future.any([wait.future, held.future]);
    }
    if (error != null) throw error;
    return super.save(note);
  }

  @override
  Future<NoteLocalSaveReceipt> saveForEditor(
      Note note, NoteEditorContext context) async {
    if (!identical(context, _context)) {
      return const NoteLocalSaveRetired(NoteSaveRetirement.contextChanged);
    }
    try {
      await save(note);
    } catch (error) {
      return NoteLocalSaveFailed(error);
    }
    final reason = retire;
    return reason == null
        ? const NoteLocalSaveStored()
        : NoteLocalSaveRetired(reason);
  }
}
