// The theme choice (redesign ADR-004): box `appearanceBox`, key `themeMode`,
// absent or unknown = System, read at startup once switching is enabled.

import 'dart:convert';
import 'dart:io';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:atomic_notes/appearance/app_icon_service.dart';
import 'package:atomic_notes/appearance/appearance_controller.dart';
import 'package:atomic_notes/appearance/appearance_preferences.dart';
import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/database/notes_repository.dart';
import 'package:atomic_notes/database/sync_status.dart';
import 'package:atomic_notes/main.dart' show MyApp;
import 'package:atomic_notes/page/settings_page.dart';
import 'package:atomic_notes/profile/profile_store.dart';
import 'package:atomic_notes/state/notes/notes_bloc.dart';
import 'package:atomic_notes/state/profile/profile_cubit.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/ui/buttons/atomic_button.dart';
import 'package:atomic_notes/ui/overlays/atomic_dialog.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../logout_orchestration_test.dart' show LogoutTestApi;
import '../notes_repository_lifecycle_test.dart' show TestVault;
import '../support/fake_energy_store.dart';

class _MemorySecureStorage extends FlutterSecureStorage {
  _MemorySecureStorage(this.values) : super();

  final Map<String, String> values;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

void main() {
  group('stored value', () {
    test('only a known name reads as that mode; anything else is System', () {
      expect(HiveAppearanceStore.decode('dark'), AppearanceMode.dark);
      expect(HiveAppearanceStore.decode('light'), AppearanceMode.light);
      expect(HiveAppearanceStore.decode('system'), AppearanceMode.system);
      for (final raw in [
        null,
        'DARK',
        'sepia',
        '',
        2,
        true,
        const {'mode': 'dark'}
      ]) {
        expect(HiveAppearanceStore.decode(raw), AppearanceMode.system,
            reason: '$raw');
      }
    });
  });

  group('device store', () {
    late Directory directory;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('atomic-appearance-');
      Hive.init(directory.path);
    });
    tearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });

    test('keeps the mode name under appearanceBox / themeMode', () async {
      final store = await HiveAppearanceStore.open();
      expect(store.read(), AppearanceMode.system, reason: 'absent');
      await store.write(AppearanceMode.dark);
      await Hive.close();

      final raw = await Hive.openBox<dynamic>('appearanceBox');
      expect(raw.toMap(), {'themeMode': 'dark'});
      expect((await HiveAppearanceStore.open()).read(), AppearanceMode.dark);
    });

    test('persists light mode separately under appearanceBox / themeMode',
        () async {
      final store = await HiveAppearanceStore.open();
      await store.write(AppearanceMode.light);
      await Hive.close();

      final raw = await Hive.openBox<dynamic>('appearanceBox');
      expect(raw.toMap(), {'themeMode': 'light'});
      expect((await HiveAppearanceStore.open()).read(), AppearanceMode.light);
    });

    test('logout local cache wipe preserves appearanceBox preference',
        () async {
      final store = await HiveAppearanceStore.open();
      await store.write(AppearanceMode.dark);

      final notesBox = await Hive.openBox('logout-appearance-notes');
      SyncStatusHelper.syncBox =
          await Hive.openBox<bool>('logout-appearance-sync');
      await SyncStatusHelper.setSyncStatus(true);
      final api = LogoutTestApi()..user = 'appearance-owner';
      final vault = TestVault();
      final repo = NotesRepository.forTest(
        box: notesBox,
        api: api,
        vault: vault,
        checkConnectivity: () async => [ConnectivityResult.wifi],
      );
      await repo.start();
      await repo.save(Note.create()..body = 'Public synced note');
      expect(await repo.syncNow(instant: true), isTrue);

      var localCleared = false;
      await repo.logoutSafely(finishLocal: (checkCurrent) async {
        checkCurrent();
        localCleared = true;
      });
      expect(localCleared, isTrue);
      expect(notesBox.isEmpty, isTrue);

      await repo.stop(waitForSync: true);
      repo.dispose();
      await Hive.close();

      expect((await HiveAppearanceStore.open()).read(), AppearanceMode.dark);
    });

    test('a corrupt value reads as System and is replaced by the next choice',
        () async {
      final raw = await Hive.openBox<dynamic>('appearanceBox');
      await raw.put('themeMode', {'schemaVersion': 9});
      final controller = AppearanceController(themeSwitchingEnabled: true);
      await controller.init();
      expect(controller.value, AppearanceMode.system);
      expect(await controller.setMode(AppearanceMode.light), isTrue);
      expect(raw.get('themeMode'), 'light');
    });

    test('init reads the stored choice', () async {
      await (await Hive.openBox<dynamic>('appearanceBox'))
          .put('themeMode', 'dark');
      final controller = AppearanceController(themeSwitchingEnabled: true);
      await controller.init();
      expect(controller.themeMode, ThemeMode.dark);
    });
  });

  group('controller', () {
    test('enables switching by default in M9 and honors disabled override', () {
      expect(kAtomicThemeSwitchingEnabled, isTrue);
      final enabled = AppearanceController(
          store: MemoryAppearanceStore(AppearanceMode.dark));
      expect(enabled.value, AppearanceMode.dark);
      expect(enabled.themeMode, ThemeMode.dark);

      final rollback = AppearanceController(
        store: MemoryAppearanceStore(AppearanceMode.dark),
        themeSwitchingEnabled: false,
      );
      expect(rollback.value, AppearanceMode.dark);
      expect(rollback.themeMode, ThemeMode.light);
    });

    test('maps each mode once switching is enabled', () {
      final controller = AppearanceController(
          store: MemoryAppearanceStore(), themeSwitchingEnabled: true);
      expect(controller.themeMode, ThemeMode.system);
      controller.value = AppearanceMode.light;
      expect(controller.themeMode, ThemeMode.light);
      controller.value = AppearanceMode.dark;
      expect(controller.themeMode, ThemeMode.dark);
    });

    test('a choice applies at once and is kept', () async {
      final store = MemoryAppearanceStore();
      final controller =
          AppearanceController(store: store, themeSwitchingEnabled: true);
      var notified = 0;
      controller.addListener(() => notified++);
      expect(await controller.setMode(AppearanceMode.dark), isTrue);
      expect(notified, 1);
      expect(store.value, AppearanceMode.dark);
    });

    test('a failed write still applies the choice and says it was not kept',
        () async {
      final store = MemoryAppearanceStore()..failWrites = true;
      final controller =
          AppearanceController(store: store, themeSwitchingEnabled: true);
      expect(await controller.setMode(AppearanceMode.dark), isFalse);
      expect(controller.value, AppearanceMode.dark);
    });

    test('a store that cannot be opened leaves System, and nothing is kept',
        () async {
      final controller = AppearanceController(themeSwitchingEnabled: true);
      await expectLater(
          controller.init(open: () => Future.error(StateError('locked'))),
          throwsStateError);
      expect(controller.value, AppearanceMode.system);
      expect(await controller.setMode(AppearanceMode.dark), isFalse);
      expect(controller.themeMode, ThemeMode.dark,
          reason: 'the choice still applies until the app closes');
    });
  });

  testWidgets('a theme change rebuilds MaterialApp, not what sits above it',
      (tester) async {
    final controller = AppearanceController(
        store: MemoryAppearanceStore(), themeSwitchingEnabled: true);
    var outerBuilds = 0;
    await tester.pumpWidget(AppearanceScope(
      controller: controller,
      child: Builder(builder: (context) {
        outerBuilds++;
        return ListenableBuilder(
          listenable: controller,
          builder: (context, _) => MaterialApp(
            themeMode: controller.themeMode,
            theme: ThemeData(brightness: Brightness.light),
            darkTheme: ThemeData(brightness: Brightness.dark),
            home: Builder(
                builder: (context) => Text(Theme.of(context).brightness.name)),
          ),
        );
      }),
    ));
    await controller.setMode(AppearanceMode.dark);
    await tester.pumpAndSettle(); // MaterialApp animates the theme change
    expect(find.text('dark'), findsOneWidget);
    expect(outerBuilds, 1);
  });

  testWidgets('reduced motion switches theme without animation frames',
      (tester) async {
    final controller = AppearanceController(
        store: MemoryAppearanceStore(), themeSwitchingEnabled: true);
    var outerBuilds = 0;
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: AppearanceScope(
        controller: controller,
        child: Builder(builder: (context) {
          outerBuilds++;
          final reduced = MediaQuery.disableAnimationsOf(context);
          return ListenableBuilder(
            listenable: controller,
            builder: (context, _) => MaterialApp(
              themeMode: controller.themeMode,
              themeAnimationDuration:
                  reduced ? Duration.zero : kThemeAnimationDuration,
              theme: ThemeData(brightness: Brightness.light),
              darkTheme: ThemeData(brightness: Brightness.dark),
              home: Builder(
                  builder: (context) =>
                      Text(Theme.of(context).brightness.name)),
            ),
          );
        }),
      ),
    ));
    expect(find.text('system'), findsNothing);
    await controller.setMode(AppearanceMode.dark);
    await tester.pump();
    expect(find.text('dark'), findsOneWidget);
    await controller.setMode(AppearanceMode.light);
    await tester.pump();
    expect(find.text('light'), findsOneWidget);
    expect(outerBuilds, 1);
  });

  group('production MyApp root', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('atomic-myapp-root-');
      Hive.init(directory.path);
      await Hive.openBox<bool>('authBox');
    });

    tearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });

    testWidgets(
        'reduced motion via MediaQuery switches MyApp theme in one frame',
        (tester) async {
      final controller = AppearanceController(
          store: MemoryAppearanceStore(AppearanceMode.light));
      addTearDown(controller.dispose);
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MyApp(appearance: controller),
      ));
      await tester.pumpAndSettle();

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeAnimationDuration, Duration.zero);
      expect(app.theme?.extension<AtomicColors>(), same(AtomicColors.light));
      expect(app.darkTheme?.extension<AtomicColors>(), same(AtomicColors.dark));

      final blocsBefore = tester.widget<BlocProvider<NotesBloc>>(
          find.byType(BlocProvider<NotesBloc>));

      BuildContext scaffoldContext() =>
          tester.element(find.byType(Scaffold).first);
      expect(Theme.of(scaffoldContext()).extension<AtomicColors>()!.canvas,
          AtomicColors.light.canvas);

      await controller.setMode(AppearanceMode.dark);
      await tester.pump();
      expect(Theme.of(scaffoldContext()).brightness, Brightness.dark);
      expect(Theme.of(scaffoldContext()).extension<AtomicColors>()!.canvas,
          AtomicColors.dark.canvas);
      final darkOverlay = tester
          .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
              find.byType(AnnotatedRegion<SystemUiOverlayStyle>).first)
          .value;
      expect(darkOverlay.systemNavigationBarColor, AtomicColors.dark.canvas);
      expect(darkOverlay.systemNavigationBarIconBrightness, Brightness.light);

      // Appearance updates never recreate top-level providers.
      expect(
          identical(
              blocsBefore,
              tester.widget<BlocProvider<NotesBloc>>(
                  find.byType(BlocProvider<NotesBloc>))),
          isTrue);

      await controller.setMode(AppearanceMode.light);
      await tester.pump();
      expect(Theme.of(scaffoldContext()).brightness, Brightness.light);
      expect(Theme.of(scaffoldContext()).extension<AtomicColors>()!.canvas,
          AtomicColors.light.canvas);
    });

    testWidgets(
        'platform accessibilityFeatures reduced motion toggles Duration.zero on bare MyApp',
        (tester) async {
      final controller = AppearanceController(
          store: MemoryAppearanceStore(AppearanceMode.light));
      addTearDown(controller.dispose);
      addTearDown(tester.platformDispatcher.clearAllTestValues);

      await tester.pumpWidget(MyApp(appearance: controller));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<MaterialApp>(find.byType(MaterialApp))
              .themeAnimationDuration,
          kThemeAnimationDuration);

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      expect(
          tester
              .widget<MaterialApp>(find.byType(MaterialApp))
              .themeAnimationDuration,
          Duration.zero);

      await controller.setMode(AppearanceMode.dark);
      await tester.pump();
      final ctx = tester.element(find.byType(Scaffold).first);
      expect(Theme.of(ctx).extension<AtomicColors>()!.canvas,
          AtomicColors.dark.canvas);
    });

    testWidgets(
        'full motion crossfades MyApp theme over kThemeAnimationDuration',
        (tester) async {
      final controller = AppearanceController(
          store: MemoryAppearanceStore(AppearanceMode.light));
      addTearDown(controller.dispose);
      await tester.pumpWidget(MyApp(appearance: controller));
      await tester.pumpAndSettle();

      expect(
          tester
              .widget<MaterialApp>(find.byType(MaterialApp))
              .themeAnimationDuration,
          kThemeAnimationDuration);

      await controller.setMode(AppearanceMode.dark);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final ctx = tester.element(find.byType(Scaffold).first);
      final midCanvas = Theme.of(ctx).extension<AtomicColors>()!.canvas;
      expect(midCanvas, isNot(AtomicColors.light.canvas));
      expect(midCanvas, isNot(AtomicColors.dark.canvas));

      await tester.pumpAndSettle();
      expect(Theme.of(ctx).extension<AtomicColors>()!.canvas,
          AtomicColors.dark.canvas);
    });
  });

  testWidgets(
      'full Settings logout integration clears auth/notes and preserves appearanceBox',
      (tester) async {
    late Directory directory;
    late Box<bool> authBox;
    late Box notesBox;
    late ApiClient api;
    late NotesRepository repo;
    late NotesBloc notesBloc;
    late ProfileCubit profileCubit;
    late AppearanceController appearance;
    late FakeEnergyStore energyStore;
    final paths = <String>[];
    var sessionEndedEvents = 0;

    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('atomic-full-logout-');
      Hive.init(directory.path);
      final store = await HiveAppearanceStore.open();
      appearance = AppearanceController(store: store);
      expect(await appearance.setMode(AppearanceMode.dark), isTrue);
    });

    authBox = await Hive.openBox<bool>('authBox', bytes: Uint8List(0));
    await authBox.put('isAuthOn', true);
    SyncStatusHelper.syncBox =
        await Hive.openBox<bool>('syncBox', bytes: Uint8List(0));
    await SyncStatusHelper.setSyncStatus(true);
    notesBox = await Hive.openBox('logout-full-notes', bytes: Uint8List(0));

    final client = MockClient((request) async {
      final path = request.url.path;
      paths.add('${request.method} $path');
      if (path == '/api/notes/logout-capability') {
        return http.Response(jsonEncode({'available': true}), 200);
      }
      if (path == '/api/notes/logout-attempt') {
        final body = jsonDecode(request.body) as Map;
        return http.Response(
            jsonEncode({
              'attemptId': body['attemptId'],
              'funding': 'emergency',
              'batches': 1,
              'costPerBatch': 0,
            }),
            200);
      }
      if (path == '/api/notes/push') {
        final body = jsonDecode(request.body) as Map;
        final rows = (body['rows'] as List).cast<Map>();
        return http.Response(
            jsonEncode({
              'results': [
                for (final row in rows)
                  {
                    'id': row['id'],
                    'ok': true,
                    'version': (row['base_version'] as int) + 1,
                    'seq': 1,
                    'updated_at': '2026-12-06T12:00:00.000Z',
                  }
              ],
              'charged': 0,
              'refunded': 0,
            }),
            200);
      }
      if (path == '/api/notes/logout-attempt/complete') {
        final body = jsonDecode(request.body) as Map;
        return http.Response(
            jsonEncode({
              'ok': true,
              'attemptId': body['attemptId'],
              'state': 'completed',
            }),
            200);
      }
      if (path == '/api/auth/logout') {
        return http.Response(jsonEncode({'ok': true}), 200);
      }
      return http.Response(jsonEncode({'error': 'unexpected_path'}), 404);
    });

    final storage = _MemorySecureStorage({
      'atomic_api_session_token': 'fixture-logout-token',
      'atomic_api_user_id': newId(),
      'atomic_api_user_email': 'appearance@example.test',
    });
    api = ApiClient.forTest(
      client: client,
      storage: storage,
      baseUrl: Uri.parse('https://fixture.invalid/api'),
    );
    await api.init();
    repo = NotesRepository.forTest(
      box: notesBox,
      api: api,
      vault: TestVault(),
      checkConnectivity: () async {
        paths.add('CONN');
        return [ConnectivityResult.wifi];
      },
    );
    await repo.start();
    await repo.save(Note.create()
      ..title = 'Unsynced note'
      ..body = 'Sync before logout');

    energyStore = FakeEnergyStore();
    notesBloc = NotesBloc(
      source: repo,
      isSyncEnabled: () => true,
      isOnline: () async => true,
    );
    profileCubit = ProfileCubit(store: ProfileStore.instance);

    final sub = api.onSessionEnded.listen((_) => sessionEndedEvents++);
    addTearDown(() async {
      await sub.cancel();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<NotesBloc>.value(value: notesBloc),
          BlocProvider<ProfileCubit>.value(value: profileCubit),
        ],
        child: AppearanceScope(
          controller: appearance,
          child: MaterialApp(
            home: SettingsPage(
              api: api,
              repository: repo,
              energy: energyStore,
              isSyncOn: () => true,
              isEncryptionOn: () => false,
              handle: () => '@owner',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings-logout')),
      300,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('settings-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('settings-logout')));
    await tester.pumpAndSettle();
    expect(find.byType(AtomicDialog<bool>), findsOneWidget);

    await tester.tap(find.widgetWithText(AtomicButton, 'Log out'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(AtomicDialog<bool>), findsNothing);

    for (var i = 0; i < 140 && (api.isSignedIn || notesBox.isNotEmpty); i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    expect(
        paths,
        containsAll([
          'CONN',
          'GET /api/notes/logout-capability',
          'POST /api/notes/logout-attempt',
          'POST /api/notes/push',
          'POST /api/notes/logout-attempt/complete',
        ]));
    expect(sessionEndedEvents, 1);
    expect(api.isSignedIn, isFalse);
    expect(authBox.get('isAuthOn'), isFalse);
    expect(SyncStatusHelper.isSyncOn, isTrue);
    expect(notesBox.isEmpty, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await notesBloc.close();
      await profileCubit.close();
      energyStore.dispose();
      appearance.dispose();
      await repo.stop();
      repo.dispose();
      await Hive.close();

      final reopened = await HiveAppearanceStore.open();
      expect(reopened.read(), AppearanceMode.dark);
      expect(reopened.readAppIcon(), AppIconStyle.light);
      final nextController = AppearanceController(
        applyAppIcon: (_) async => true,
        readPlatformAppIcon: () async => AppIconStyle.light,
      );
      await nextController.init();
      expect(nextController.value, AppearanceMode.dark);
      expect(nextController.themeMode, ThemeMode.dark);
      expect(nextController.appIcon.value, AppIconStyle.light);
      nextController.dispose();

      await Hive.close();
      await directory.delete(recursive: true);
    });
  });

  group('app icon preference', () {
    test(
        'all four launcher choices round-trip through storage and native names',
        () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? nativeIcon;
      final store = MemoryAppearanceStore();
      final controller = AppearanceController(store: store);
      addTearDown(controller.dispose);
      messenger.setMockMethodCallHandler(AppIconService.channel, (call) async {
        if (call.method == 'getIcon') return nativeIcon;
        expect(call.method, 'setIcon');
        nativeIcon = (call.arguments as Map)['icon'] as String;
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(AppIconService.channel, null));
      for (final choice in AppIconStyle.values) {
        expect((await controller.setAppIcon(choice)).persisted, isTrue);
        expect(store.readAppIcon(), choice);
        expect(HiveAppearanceStore.decodeAppIcon(choice.name), choice);
        expect(await AppIconService.readCurrent(), choice);
      }
    });

    test('unknown raw values decode to light icon', () {
      expect(HiveAppearanceStore.decodeAppIcon('dark'), AppIconStyle.dark);
      expect(HiveAppearanceStore.decodeAppIcon('light'), AppIconStyle.light);
      for (final raw in [null, '', 'DARK', 42, false]) {
        expect(HiveAppearanceStore.decodeAppIcon(raw), AppIconStyle.light);
      }
    });

    test('setAppIcon persists choice and calls platform channel', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.notes.atomic/app_icon'),
        (call) async {
          calls.add(call);
          return null;
        },
      );
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('com.notes.atomic/app_icon'), null));

      final store = MemoryAppearanceStore();
      final controller = AppearanceController(store: store);
      addTearDown(controller.dispose);
      final result = await controller.setAppIcon(AppIconStyle.dark);
      expect(result, (applied: true, persisted: true));
      expect(controller.appIcon.value, AppIconStyle.dark);
      expect(store.appIcon, AppIconStyle.dark);
      expect(calls.single.method, 'setIcon');
      expect(calls.single.arguments, {'icon': 'dark'});
    });

    test('startup reports the active icon when Android rejects the saved icon',
        () async {
      final store =
          MemoryAppearanceStore(AppearanceMode.dark, AppIconStyle.dark);
      final controller = AppearanceController(
        readPlatformAppIcon: () async => AppIconStyle.light,
        applyAppIcon: (_) async => false,
      );
      addTearDown(controller.dispose);
      await controller.init(open: () async => store);
      expect(controller.appIcon.value, AppIconStyle.light);
      expect(store.appIcon, AppIconStyle.dark);
      expect(controller.value, AppearanceMode.dark);
    });

    test('setAppIcon keeps previous value when OS icon switch fails', () async {
      final store = MemoryAppearanceStore();
      final controller = AppearanceController(
        store: store,
        applyAppIcon: (_) async => false,
      );
      addTearDown(controller.dispose);
      final result = await controller.setAppIcon(AppIconStyle.dark);
      expect(result, (applied: false, persisted: false));
      expect(controller.appIcon.value, AppIconStyle.light);
      expect(store.appIcon, AppIconStyle.light);
    });

    test(
        'init reconciles platform alias when it differs from stored preference',
        () async {
      final applied = <AppIconStyle>[];
      final store =
          MemoryAppearanceStore(AppearanceMode.dark, AppIconStyle.dark);
      final controller = AppearanceController(
        applyAppIcon: (style) async {
          applied.add(style);
          return true;
        },
        readPlatformAppIcon: () async => AppIconStyle.light,
      );
      addTearDown(controller.dispose);
      await controller.init(open: () async => store);
      expect(controller.appIcon.value, AppIconStyle.dark);
      expect(applied, [AppIconStyle.dark]);
    });
  });
}
