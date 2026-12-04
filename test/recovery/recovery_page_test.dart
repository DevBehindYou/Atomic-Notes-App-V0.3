import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/recovery/archive_manifest.dart';
import 'package:atomic_notes/recovery/export_writer.dart';
import 'package:atomic_notes/recovery/import_validator.dart';
import 'package:atomic_notes/recovery/recovery_page.dart';
import 'package:atomic_notes/recovery/restore_coordinator.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/ui/headers/page_header.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _time = DateTime.utc(2026, 11, 8, 9);
const _vault = ArchiveVault(
    encVersion: 1, kdfMemory: 65536, kdfIterations: 3, kdfParallelism: 1);
String _id(String c) => '${c * 8}-${c * 4}-4${c * 3}-8${c * 3}-${c * 12}';
Note _note(String c, String title) =>
    Note(id: _id(c), title: title, createdAt: _time, updatedAt: _time);

ArchiveKey _key() {
  final random = Random(3);
  return ArchiveKey.forTesting(
      SecretKey(List<int>.generate(32, (_) => random.nextInt(256))),
      List<int>.generate(16, (_) => random.nextInt(256)));
}

class _Target implements ExportTarget {
  _Target({this.failOnWrite = false, this.gate});
  final bool failOnWrite;
  final Completer<void>? gate;
  final _bytes = BytesBuilder();
  Uint8List? committed;
  bool aborted = false;
  @override
  Future<void> open() async {}
  @override
  Future<void> write(List<int> bytes) async {
    if (failOnWrite) throw const FileSystemExceptionLike();
    await gate?.future;
    _bytes.add(bytes);
  }

  @override
  Future<void> commit() async => committed = _bytes.toBytes();
  @override
  Future<void> abort() async => aborted = true;
}

class FileSystemExceptionLike implements Exception {
  const FileSystemExceptionLike();
}

class _Store implements RestoreStore {
  _Store(this.target);
  final Map<String, Map<String, Object?>> target;
  Map<String, Object?>? marker;
  final staging = <String, Map<String, Map<String, Object?>>>{};
  final backups = <String, Map<String, Map<String, Object?>?>>{};
  @override
  Future<Map<String, Object?>?> current(String id) async => target[id];
  @override
  Future<RestoreMarker?> readMarker() async =>
      marker == null ? null : RestoreMarker.fromJson(marker!);
  @override
  Future<void> writeMarker(RestoreMarker m) async => marker = m.toJson();
  @override
  Future<void> clearMarker() async => marker = null;
  @override
  Future<void> stage(String op, String id, Map<String, Object?> r) async =>
      (staging[op] ??= {})[id] = r;
  @override
  Future<Map<String, Object?>?> staged(String op, String id) async =>
      staging[op]?[id];
  @override
  Future<void> discardStaged(String op) async => staging.remove(op);
  @override
  Future<bool> hasBackup(String op, String id) async =>
      backups[op]?.containsKey(id) ?? false;
  @override
  Future<void> backup(String op, String id, Map<String, Object?>? p) async =>
      (backups[op] ??= {})[id] = p;
  @override
  Future<void> put(String id, Map<String, Object?> r) async => target[id] = r;
}

class _Ports implements RecoveryPorts, LocalNotesView {
  _Ports({this.target});
  final store = _Store({
    _id('a'): _note('a', 'Device A').toMap(),
    _id('b'): _note('b', 'Device B').toMap(),
  });
  ExportTarget Function()? target;
  final targets = <_Target>[];
  ArchiveByteSource Function()? archive;
  BackupRecord? last;
  int recorded = 0;

  /// Rows exported as they are, e.g. sealed vault notes.
  final extra = <ArchiveSource>[];

  @override
  int get savedLocally => store.target.length;
  @override
  String? get cloudStatus => null;
  @override
  BackupRecord? get lastBackup => last;
  @override
  Future<void> recordBackup(BackupRecord record) async {
    recorded++;
    last = record;
  }

  @override
  Future<List<ArchiveSource>> snapshot() async => [
        for (final value in store.target.values)
          ArchiveSource(Note.fromMap(value)),
        ...extra,
      ];
  @override
  ArchiveVault? get vault => _vault;
  @override
  ExportTarget newExportTarget() {
    final made = target?.call() ?? _Target();
    if (made is _Target) targets.add(made);
    return made;
  }

  @override
  Future<ArchiveByteSource Function()?> pickArchive() async => archive;
  @override
  LocalNotesView get local => this;
  @override
  RestoreStore get restoreStore => store;
  @override
  Note? byId(String id) {
    final value = store.target[id];
    return value == null ? null : Note.fromMap(value);
  }
}

Future<Uint8List> _archive(List<Note> notes, {ArchiveKey? key}) async {
  final target = _Target();
  await ExportWriter(clock: () => _time).write(
      target, [for (final n in notes) ArchiveSource(n)],
      key: key, vault: _vault);
  return target.committed!;
}

Future<void> _open(WidgetTester tester, _Ports ports,
    {bool enabled = true,
    Future<ArchiveKey> Function(String, ArchiveHeader)? openKey}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(600, 1400);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      home: RecoveryPage(
          ports: ports,
          enabled: enabled,
          deriveKey: (_) async => _key(),
          openKey: openKey ?? (_, __) async => _key())));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

void main() {
  testWidgets('behind its feature gate the page offers nothing',
      (tester) async {
    expect(RecoveryFeature.enabled, isFalse, reason: 'off in default builds');
    await _open(tester, _Ports(), enabled: false);
    expect(find.byKey(const ValueKey('recovery-unavailable')), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-export')), findsNothing);
    expect(find.byKey(const ValueKey('recovery-open')), findsNothing);
  });

  testWidgets(
      'raw gated password field masks input without autocorrect or suggestions',
      (tester) async {
    expect(RecoveryFeature.enabled, isFalse);
    await _open(tester, _Ports(), enabled: true);
    final finder = find.byKey(const ValueKey('recovery-password'));
    final field = tester.widget<TextField>(finder);
    final editable = tester.widget<EditableText>(
        find.descendant(of: finder, matching: find.byType(EditableText)));
    expect(field.obscureText, isTrue);
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    expect([
      editable.obscureText,
      editable.autocorrect,
      editable.enableSuggestions,
    ], [
      true,
      false,
      false,
    ]);

    await tester.enterText(finder, 'synthetic-passphrase');
    expect(field.controller!.text, 'synthetic-passphrase');
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved locally, cloud and backup are separate facts',
      (tester) async {
    await _open(tester, _Ports());
    expect(_text(tester, 'recovery-local'), '2 notes saved on this device');
    expect(_text(tester, 'recovery-cloud'), 'Cloud sync status unknown');
    expect(
        _text(tester, 'recovery-backup'), 'No backup made on this device yet');
  });

  testWidgets('a finished backup is recorded, with progress', (tester) async {
    final ports = _Ports();
    await _open(tester, ports);
    await tester.enterText(
        find.byKey(const ValueKey('recovery-password')), 'pw');
    await tester.tap(find.byKey(const ValueKey('recovery-export')));
    await _settle(tester);
    expect(ports.recorded, 1);
    expect(ports.last!.notes, 2);
    expect(ports.last!.encrypted, isTrue);
    expect(_text(tester, 'recovery-message'), 'Backup saved: 2 notes.');
    expect(
        _text(tester, 'recovery-backup'), startsWith('Last backup: 2 notes'));
    expect(ports.targets.single.committed, isNotNull);
  });

  testWidgets('a failed backup never marks a backup as made', (tester) async {
    final ports = _Ports(target: () => _Target(failOnWrite: true));
    await _open(tester, ports);
    await tester.tap(find.byKey(const ValueKey('recovery-export')));
    await _settle(tester);
    expect(ports.recorded, 0);
    expect(ports.targets.single.aborted, isTrue);
    expect(_text(tester, 'recovery-message'),
        'The export could not be written. Your notes are unchanged.');
    expect(
        _text(tester, 'recovery-backup'), 'No backup made on this device yet');
  });

  testWidgets('a cancelled backup never marks a backup as made',
      (tester) async {
    final gate = Completer<void>();
    final ports = _Ports(target: () => _Target(gate: gate));
    await _open(tester, ports);
    await tester.tap(find.byKey(const ValueKey('recovery-export')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('recovery-progress')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('recovery-cancel')));
    gate.complete();
    await _settle(tester);
    expect(ports.recorded, 0);
    expect(ports.targets.single.committed, isNull);
    expect(_text(tester, 'recovery-message'), contains('Backup cancelled'));
  });

  testWidgets('restore needs every conflict chosen, then reports the result',
      (tester) async {
    final ports = _Ports();
    final bytes = await tester.runAsync(() => _archive(
        [_note('a', 'Device A'), _note('b', 'Backup B'), _note('e', 'New E')]));
    ports.archive = () => ArchiveByteSource.bytes(bytes!);
    await _open(tester, ports);
    await tester.tap(find.byKey(const ValueKey('recovery-open')));
    await _settle(tester);
    final restore = find.byKey(const ValueKey('import-preview-restore'));
    await tester.ensureVisible(restore);
    expect(tester.widget<FilledButton>(restore).onPressed, isNull,
        reason: 'the differing note has no choice yet');
    expect(find.textContaining('Device B'), findsNothing,
        reason: 'the preview shows no note content');
    final choice = find.byKey(ValueKey('recovery-choice-${_id('b')}'));
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pump();
    await tester.ensureVisible(restore);
    await tester.tap(restore);
    await _settle(tester);
    expect(_text(tester, 'recovery-message'),
        'Restored 2 notes. 0 kept as they were on this device.');
    expect(ports.store.target[_id('b')]!['title'], 'Backup B');
    expect(ports.store.target[_id('e')]!['title'], 'New E');
    expect(ports.store.backups.values.single[_id('b')]!['title'], 'Device B');
  });

  testWidgets('a protected backup stays locked until its password is given',
      (tester) async {
    final ports = _Ports();
    final bytes = await tester
        .runAsync(() => _archive([_note('e', 'New E')], key: _key()));
    ports.archive = () => ArchiveByteSource.bytes(bytes!);
    await _open(tester, ports);
    await tester.tap(find.byKey(const ValueKey('recovery-open')));
    await _settle(tester);
    expect(find.textContaining('export password'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('recovery-password')), 'pw');
    final unlock = find.byKey(const ValueKey('recovery-unlock'));
    await tester.ensureVisible(unlock);
    await tester.tap(unlock);
    await _settle(tester);
    expect(find.text('1 note'), findsOneWidget);
  });

  testWidgets('a backup holding vault notes says they cannot be restored',
      (tester) async {
    final ports = _Ports()
      ..extra.add(ArchiveSource(
          Note(id: _id('f'), createdAt: _time, updatedAt: _time),
          sealedPayload: 'sealed-payload'));
    await _open(tester, ports);
    await tester.tap(find.byKey(const ValueKey('recovery-export')));
    await _settle(tester);
    expect(ports.last!.sealed, 1);
    expect(
        _text(tester, 'recovery-message'),
        'Backup saved: 3 notes. 1 encrypted vault note is included but '
        'cannot be restored from a backup yet.');
    expect(_text(tester, 'recovery-backup'),
        contains('cannot be restored from a backup yet'));

    // Restoring that same backup is refused, and nothing is written.
    final bytes = ports.targets.single.committed!;
    ports.archive = () => ArchiveByteSource.bytes(bytes);
    final before = Map.of(ports.store.target);
    await tester.tap(find.byKey(const ValueKey('recovery-open')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('import-preview-issues')), findsOneWidget);
    final restore = find.byKey(const ValueKey('import-preview-restore'));
    await tester.ensureVisible(restore);
    expect(tester.widget<FilledButton>(restore).onPressed, isNull);
    expect(ports.store.target, before);
  });

  testWidgets('unsupported password settings are refused before derivation',
      (tester) async {
    final ports = _Ports();
    final bytes = await tester
        .runAsync(() => _archive([_note('e', 'New E')], key: _key()));
    // 4 GiB of Argon2id memory in the unauthenticated header.
    final hostile = Uint8List.fromList(bytes!)
      ..setRange(7, 11, [0xff, 0xff, 0xff, 0xff]);
    ports.archive = () => ArchiveByteSource.bytes(hostile);
    var derivations = 0;
    await _open(tester, ports, openKey: (_, __) async {
      derivations++;
      return _key();
    });
    await tester.enterText(
        find.byKey(const ValueKey('recovery-password')), 'pw');
    await tester.tap(find.byKey(const ValueKey('recovery-open')));
    await _settle(tester);
    expect(derivations, 0);
    expect(_text(tester, 'recovery-message'),
        contains('password settings this version does not support'));
    expect(find.byKey(const ValueKey('import-preview-restore')), findsNothing);
  });

  testWidgets(
      'header shows accessible title and Back button with 48 dp target, '
      'clears status bar, and exits cleanly via keyboard when enabled or gated',
      (tester) async {
    expect(RecoveryFeature.enabled, isFalse);
    for (final enabled in [false, true]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 900);
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.reset);

      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('recovery-header-$enabled'),
            theme: AtomicTheme.light,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            RecoveryPage(ports: _Ports(), enabled: enabled),
                      ),
                    ),
                    child: const Text('Open recovery'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open recovery'));
        await tester.pumpAndSettle();

        expect(find.byType(AtomicPageHeader), findsOneWidget);
        expect(find.byIcon(AtomicIcons.arrowLeft), findsOneWidget);
        expect(find.byTooltip('Back'), findsOneWidget);

        final backData =
            tester.getSemantics(find.bySemanticsLabel('Back')).getSemanticsData();
        expect(backData.flagsCollection.isButton, isTrue);
        expect(backData.hasAction(SemanticsAction.tap), isTrue);

        final backSize = tester.getSize(find.bySemanticsLabel('Back'));
        expect(backSize.width, greaterThanOrEqualTo(48));
        expect(backSize.height, greaterThanOrEqualTo(48));

        final titleFinder = find.descendant(
            of: find.byType(AtomicPageHeader),
            matching: find.text('Backup and restore'));
        expect(titleFinder, findsOneWidget);
        expect(tester.getRect(titleFinder).top, greaterThanOrEqualTo(24));
        expect(
            tester.getSemantics(titleFinder).getSemanticsData().flagsCollection.isHeader,
            isTrue);

        Focus.of(tester.element(find.byIcon(AtomicIcons.arrowLeft)))
            .requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(enabled
            ? LogicalKeyboardKey.space
            : LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Open recovery'), findsOneWidget);
        expect(find.byType(RecoveryPage), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        handle.dispose();
      }
    }
  });

  testWidgets(
      'header Back pops cleanly during an active export without recording a backup',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1400);
    addTearDown(tester.view.reset);

    final gate = Completer<void>();
    final ports = _Ports(target: () => _Target(gate: gate));
    await tester.pumpWidget(
      MaterialApp(
        theme: AtomicTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RecoveryPage(ports: ports, enabled: true),
                  ),
                ),
                child: const Text('Open recovery'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open recovery'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('recovery-export')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('recovery-progress')), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-cancel')), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Open recovery'), findsOneWidget);
    expect(find.byType(RecoveryPage), findsNothing);

    gate.complete();
    await _settle(tester);
    expect(ports.recorded, 0);
    expect(ports.targets.single.committed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Back arrow points left in LTR and right in RTL, moves to trailing edge, '
      'and exits cleanly in RTL', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);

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
                      builder: (_) => RecoveryPage(ports: _Ports(), enabled: true),
                    ),
                  ),
                  child: const Text('Open recovery'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open recovery'));
      await tester.pumpAndSettle();

      final arrow = _inspectRecoveryHeaderArrow(tester);
      axes[direction] = arrow.effectiveLeftAxis;
      centers[direction] = arrow.centerX;

      final backSize = tester.getSize(find.bySemanticsLabel('Back'));
      expect(backSize.width, greaterThanOrEqualTo(48));
      expect(backSize.height, greaterThanOrEqualTo(48));
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Open recovery'), findsOneWidget);
      expect(find.byType(RecoveryPage), findsNothing);
    }

    expect(centers[TextDirection.ltr]!, lessThan(160));
    expect(centers[TextDirection.rtl]!, greaterThan(160));
    expect(axes[TextDirection.ltr]!, greaterThan(0));
    expect(axes[TextDirection.rtl]!, lessThan(0));
  });

  group('header and preview layout across palettes at 320 dp and 2.0 text', () {
    for (final MapEntry(key: name, value: theme) in {
      'light': AtomicTheme.light,
      'dark': AtomicTheme.dark,
    }.entries) {
      for (final direction in TextDirection.values) {
        testWidgets(
            '$name (${direction.name}) fits cleanly, clears padding, and preserves preview consent',
            (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 640);
          tester.view.padding = const FakeViewPadding(top: 24);
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final ports = _Ports();
          final bytes = await tester.runAsync(() => _archive(
              [_note('a', 'Device A'), _note('b', 'Backup B'), _note('e', 'New E')]));
          ports.archive = () => ArchiveByteSource.bytes(bytes!);

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) =>
                  Directionality(textDirection: direction, child: child!),
              home: RecoveryPage(ports: ports, enabled: true),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          expect(find.byType(AtomicPageHeader), findsOneWidget);
          final titleFinder = find.descendant(
              of: find.byType(AtomicPageHeader),
              matching: find.text('Backup and restore'));
          expect(titleFinder, findsOneWidget);
          final colors = theme.extension<AtomicColors>()!;
          expect(tester.widget<Text>(titleFinder).style?.color, colors.textPrimary);

          final backFinder = find.byTooltip('Back');
          expect(backFinder.hitTestable(), findsOneWidget);
          final backRect = tester.getRect(backFinder);
          expect(backRect.top, greaterThanOrEqualTo(24));
          expect(backRect.right, lessThanOrEqualTo(320));
          expect(tester.getRect(titleFinder).right, lessThanOrEqualTo(320));

          final arrow = _inspectRecoveryHeaderArrow(tester);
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

          final verticalList = find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down);
          final openButton = find.byKey(const ValueKey('recovery-open'));
          await tester.scrollUntilVisible(openButton, 80,
              scrollable: verticalList);
          await tester.ensureVisible(openButton);
          await tester.pumpAndSettle();
          expect(openButton.hitTestable(), findsOneWidget);
          await tester.tap(openButton);
          await _settle(tester);
          expect(tester.takeException(), isNull);

          final restore = find.byKey(const ValueKey('import-preview-restore'));
          await tester.scrollUntilVisible(restore, 80, scrollable: verticalList);
          await tester.ensureVisible(restore);
          await tester.pumpAndSettle();
          expect(tester.widget<FilledButton>(restore).onPressed, isNull,
              reason: 'consent requires every differing note choice first');

          final choice = find.byKey(ValueKey('recovery-choice-${_id('b')}'));
          await tester.scrollUntilVisible(choice, 80, scrollable: verticalList);
          await tester.ensureVisible(choice);
          await tester.pumpAndSettle();
          expect(choice.hitTestable(), findsOneWidget);
          await tester.tap(choice);
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(restore, -80,
              scrollable: verticalList);
          await tester.ensureVisible(restore);
          await tester.pumpAndSettle();
          expect(restore.hitTestable(), findsOneWidget);
          expect(tester.widget<FilledButton>(restore).onPressed, isNotNull);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}

({IconData icon, Color? color, double centerX, double effectiveLeftAxis})
    _inspectRecoveryHeaderArrow(WidgetTester tester) {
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
