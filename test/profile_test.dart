// Profile: the bundled avatars, the avatar popup, and the profile page.
// None of it needs Hive or the network.

import 'dart:io';

import 'package:atomic_notes/page/endpage/edit_profile_page.dart';
import 'package:atomic_notes/profile/profile_store.dart';
import 'package:atomic_notes/state/profile/profile_cubit.dart';
import 'package:atomic_notes/ui/overlays/avatar_picker_sheet.dart';
import 'package:atomic_notes/utility/component/profile_avatar.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// The app with the profile state above it, as [AppBlocs] puts it in the real app.
Widget _app(Widget home, {Map<String, WidgetBuilder> routes = const {}}) =>
    BlocProvider<ProfileCubit>(
      create: (_) => ProfileCubit(store: ProfileStore.instance),
      child: MaterialApp(routes: routes, home: home),
    );

Future<void> _openPicker(WidgetTester tester) async {
  await tester.pumpWidget(
    _app(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => AvatarPickerSheet.show(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() async {
    await ProfileStore.instance.setAvatar(null);
    await ProfileStore.instance.setPublicProfile(true);
  });

  group('avatars', () {
    test('there are 14, and every file is on disk and bundled', () {
      expect(Avatars.all.length, 14);
      expect(Avatars.all.toSet().length, 14);
      for (final path in Avatars.all) {
        expect(File(path).existsSync(), isTrue, reason: path);
      }
      // Nothing in the folder is left out of the list.
      final onDisk = Directory('assets/Avatars')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.png'))
          .length;
      expect(onDisk, Avatars.all.length);

      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('- assets/Avatars/men/'));
      expect(pubspec, contains('- assets/Avatars/women/'));
    });
  });

  group('profile store', () {
    test('remembers the last username for offline starts', () async {
      expect(ProfileStore.instance.cachedUsername, isNull);
      await ProfileStore.instance.cacheUsername('ada');
      expect(ProfileStore.instance.cachedUsername, 'ada');
      await ProfileStore.instance.cacheUsername('');
      expect(ProfileStore.instance.cachedUsername, isNull);
    });

    test('starts on the default photo', () {
      expect(ProfileStore.instance.avatarAsset, Avatars.defaultAsset);
      expect(ProfileStore.instance.hasCustomAvatar, isFalse);
    });

    test('keeps a chosen avatar, tells listeners, and resets', () async {
      int heard = 0;
      void listener() => heard++;
      ProfileStore.instance.addListener(listener);
      addTearDown(() => ProfileStore.instance.removeListener(listener));

      await ProfileStore.instance.setAvatar(Avatars.all[4]);
      expect(ProfileStore.instance.avatarAsset, Avatars.all[4]);
      expect(ProfileStore.instance.hasCustomAvatar, isTrue);
      expect(heard, 1);

      await ProfileStore.instance.setAvatar(null);
      expect(ProfileStore.instance.avatarAsset, Avatars.defaultAsset);
      expect(heard, 2);
    });

    test('ignores anything that is not a bundled avatar', () async {
      await ProfileStore.instance.setAvatar('assets/../secret.png');
      expect(ProfileStore.instance.avatarAsset, Avatars.defaultAsset);
    });

    test('public profile defaults on and can be switched', () async {
      expect(ProfileStore.instance.publicProfile, isTrue);
      await ProfileStore.instance.setPublicProfile(false);
      expect(ProfileStore.instance.publicProfile, isFalse);
    });
  });

  group('avatar popup', () {
    for (final ratio in [1.0, 2.75, 3.0, 6.0]) {
      testWidgets('picker bounds all avatar decodes at ${ratio}x',
          (tester) async {
        _phone(tester);
        tester.view.devicePixelRatio = ratio;
        tester.view.physicalSize = const Size(360, 800) * ratio;
        await _openPicker(tester);
        for (final path in Avatars.all) {
          final image = find.descendant(
            of: find.byKey(ValueKey(path)),
            matching: find.byType(Image),
          );
          final provider = tester.widget<Image>(image).image;
          final size = tester.getSize(image);
          expect(size, const Size.square(58));
          final pixels = (size.width * ratio).ceil();
          if (pixels < 306) {
            expect(provider, isA<ResizeImage>());
            final resized = provider as ResizeImage;
            expect(resized.width, pixels);
            expect((resized.imageProvider as AssetImage).assetName, path);
          } else {
            expect((provider as AssetImage).assetName, path);
          }
        }
      });
    }

    testWidgets('shows all 14, and tapping one sets it and closes',
        (tester) async {
      _phone(tester);
      await _openPicker(tester);

      for (final path in Avatars.all) {
        expect(find.byKey(ValueKey(path)), findsOneWidget, reason: path);
      }
      // No default-photo button until something else is chosen.
      expect(find.text('Use default photo'), findsNothing);

      await tester.tap(find.byKey(ValueKey(Avatars.all[5])));
      await tester.pumpAndSettle();

      expect(ProfileStore.instance.avatarAsset, Avatars.all[5]);
      expect(find.byType(AvatarPickerSheet), findsNothing);
    });

    testWidgets('marks the current avatar and can go back to the default',
        (tester) async {
      _phone(tester);
      await ProfileStore.instance.setAvatar(Avatars.all[2]);
      await _openPicker(tester);

      expect(find.byIcon(AtomicIcons.check), findsOneWidget);
      await tester.tap(find.text('Use default photo'));
      await tester.pumpAndSettle();

      expect(ProfileStore.instance.avatarAsset, Avatars.defaultAsset);
      expect(find.byType(AvatarPickerSheet), findsNothing);
    });
  });

  testWidgets('the avatar widget follows the store', (tester) async {
    _phone(tester);
    await tester
        .pumpWidget(_app(const Scaffold(body: ProfileAvatar(size: 64))));
    String shown() =>
        (tester.widget<Image>(find.byType(Image)).image as AssetImage)
            .assetName;

    expect(shown(), Avatars.defaultAsset);
    await ProfileStore.instance.setAvatar(Avatars.all[9]);
    await tester.pump();
    expect(shown(), Avatars.all[9]);
  });

  group('profile page', () {
    Future<void> openPage(WidgetTester tester) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(
          const EditProfilePage(),
          routes: {'/twofactor': (_) => const Scaffold(body: Text('2FA PAGE'))},
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('lists account, privacy and security', (tester) async {
      await openPage(tester);

      expect(find.text('Account'), findsOneWidget);
      expect(find.text('Privacy and security'), findsOneWidget);
      expect(find.text('Username'), findsOneWidget);
      // No signed-in email in tests: the row says what it is.
      expect(find.text('Email'), findsOneWidget);
      expect(find.text('Public profile'), findsOneWidget);
      expect(find.text('Two-factor authentication'), findsOneWidget);
      expect(find.text('Connected accounts'), findsOneWidget);
    });

    testWidgets('connected accounts shows Google and nothing else',
        (tester) async {
      await openPage(tester);

      expect(find.text('Google · Connected'), findsOneWidget);
      expect(find.text('GitHub'), findsNothing);
      expect(find.text('Discord'), findsNothing);
    });

    testWidgets('two-factor is off by default and its row opens the page',
        (tester) async {
      await openPage(tester);

      expect(find.text('Off'), findsOneWidget);
      await tester.ensureVisible(find.text('Two-factor authentication'));
      await tester.pump();
      await tester.tap(find.text('Two-factor authentication'));
      await tester.pumpAndSettle();

      expect(find.text('2FA PAGE'), findsOneWidget);
    });

    testWidgets('the public profile switch is remembered', (tester) async {
      await openPage(tester);

      await tester.ensureVisible(find.byKey(const ValueKey('profile-public')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('profile-public')));
      await tester.pump();

      expect(ProfileStore.instance.publicProfile, isFalse);
    });

    testWidgets('the camera badge opens the avatar popup', (tester) async {
      await openPage(tester);

      await tester.tap(find.byKey(const ValueKey('profile-photo')));
      await tester.pumpAndSettle();

      expect(find.byType(AvatarPickerSheet), findsOneWidget);
    });
  });
}
