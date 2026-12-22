// Screenshots contain only the synthetic records below, never account data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/database/notification_models.dart';
import 'package:atomic_notes/database/notifications_source.dart';
import 'package:atomic_notes/page/home_page.dart';
import 'package:atomic_notes/page/main_page.dart';
import 'package:atomic_notes/page/notes_editor_page.dart';
import 'package:atomic_notes/profile/profile_source.dart';
import 'package:atomic_notes/profile/profile_store.dart';
import 'package:atomic_notes/state/notes/notes_bloc.dart';
import 'package:atomic_notes/state/notifications/notifications_cubit.dart';
import 'package:atomic_notes/state/profile/profile_cubit.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_notes_source.dart';

class _PreviewNotifications extends ChangeNotifier
    implements NotificationsSource {
  @override
  List<AppNotification> get items => const [];
  @override
  bool get loading => false;
  @override
  String? get error => null;
  @override
  Future<void> refresh() async {}
  @override
  Future<void> markRead(String id) async {}
  @override
  Future<void> markOpened(String id) async {}
  @override
  Future<void> markAllRead() async {}
  @override
  Set<String> get acknowledging => const {};
  @override
  Future<void> acknowledge(String id) async {}
  @override
  Future<void> dismiss(String id) async {}
}

class _PreviewProfile extends ChangeNotifier implements ProfileSource {
  @override
  String get avatarAsset => Avatars.defaultAsset;
  @override
  bool get publicProfile => true;
  @override
  Future<void> setAvatar(String? asset) async {}
  @override
  Future<void> setPublicProfile(bool value) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
    for (final family in ['Figtree', 'JetBrainsMono', 'AtomicIcons']) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load(
              'assets/fonts/$family${family == 'AtomicIcons' ? '.ttf' : '-Regular.ttf'}')))
          .load();
    }
  });

  for (final scene in [
    'home',
    'text',
    'checklist',
    'home-collapsed',
    'cloud-busy',
  ]) {
    testWidgets('preview_$scene', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final featured = Note(
        id: 'synthetic-pinned',
        title: 'Morning pages: slow start',
        body:
            'Woke before the alarm. Tea first, phone later.\nThree things to protect today.',
        pinned: true,
        updatedAt: DateTime(2026, 10, 12, 7, 10),
      );
      final checklist = Note(
        id: 'synthetic-checklist',
        title: 'Grocery run',
        kind: NoteKind.todo,
        items: [
          TodoItem(text: 'Lemons', done: true),
          TodoItem(text: 'Sourdough', done: true),
          TodoItem(text: 'Basil'),
        ],
        updatedAt: DateTime(2026, 10, 11),
      );
      final source = FakeNotesSource(
        notes: [
          featured,
          checklist,
          Note(
            id: 'synthetic-call',
            title: 'Q4 planning call',
            body: 'Ship offline search first. Sync conflicts after.',
          ),
          Note(
            id: 'synthetic-book',
            title: 'Book notes: chapter 4',
            body: 'Attention is a budget. Spend it on purpose.',
          ),
          Note(
            id: 'synthetic-weekend',
            title: 'Weekend, gently',
            body: 'Family, walking, reading.',
          ),
        ],
      );
      final notificationsSource = _PreviewNotifications();
      final notifications = NotificationsCubit(source: notificationsSource);
      final profileSource = _PreviewProfile();
      final profile = ProfileCubit(store: profileSource);
      final bloc = NotesBloc(
        source: source,
        isSyncEnabled: () => true,
        isOnline: () async => true,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
        await notifications.close();
        await profile.close();
        notificationsSource.dispose();
        profileSource.dispose();
        source.dispose();
      });
      final homeScene = scene.startsWith('home') || scene == 'cloud-busy';
      Widget notesHome() => BlocProvider<NotesBloc>.value(
            value: bloc,
            child: HomePage(now: () => DateTime(2026, 10, 14, 20)),
          );
      Widget cloudBusyHome() => MultiBlocProvider(
            providers: [
              BlocProvider<NotesBloc>.value(value: bloc),
              BlocProvider<NotificationsCubit>.value(value: notifications),
              BlocProvider<ProfileCubit>.value(value: profile),
            ],
            child: MainPage(
              refreshHandle: () async {},
              energyIntroSeen: () => true,
            ),
          );
      if (scene == 'cloud-busy') {
        source.changeBehindTheScenes(() => source.isSyncing = true);
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: AtomicTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: RepaintBoundary(key: key, child: child!),
          ),
          home: homeScene
              ? (scene == 'cloud-busy' ? cloudBusyHome() : notesHome())
              : NotesEditorPage(note: scene == 'text' ? featured : checklist),
        ),
      );
      await tester.pumpAndSettle();
      if (homeScene) {
        final artwork = find.descendant(
          of: find.byKey(const ValueKey('mascot-character')),
          matching: find.byType(RawImage),
        );
        // Native codec work must run outside the test's fake async clock.
        for (var attempt = 0; attempt < 100; attempt++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
          if (artwork
              .evaluate()
              .any((element) => (element.widget as RawImage).image != null)) {
            break;
          }
        }
        expect(tester.widget<RawImage>(artwork).image, isNotNull);
      }
      if (scene == 'home-collapsed') {
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        // No timed collapse any more: the strip is still whole.
        expect(
          find.byKey(const ValueKey('notes-welcome-section')).hitTestable(),
          findsOneWidget,
        );
      }
      if (scene == 'cloud-busy') {
        expect(find.byKey(const ValueKey('home-sync-ring')), findsOneWidget);
        final target =
            tester.getSize(find.bySemanticsLabel('Sync now, syncing'));
        expect(target.width, greaterThanOrEqualTo(48));
        expect(target.height, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
      if (Platform.environment['ATOMIC_UI_CAPTURE'] == 'true') {
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final directory = Directory('ci-notes-ui-previews');
            await directory.create();
            await File(
              '${directory.path}/$scene.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
