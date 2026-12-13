import 'dart:ui' as ui;

import 'package:atomic_notes/utility/component/atomic_splash_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> open(WidgetTester tester,
    {Brightness brightness = Brightness.light,
    bool reducedMotion = false,
    bool active = true}) async {
  await tester.pumpWidget(MaterialApp(
    themeAnimationDuration: Duration.zero,
    theme: ThemeData(brightness: brightness),
    home: MediaQuery(
      data:
          MediaQueryData(devicePixelRatio: 4, disableAnimations: reducedMotion),
      child: TickerMode(
        enabled: active,
        child: const AtomicSplashMark(size: 144),
      ),
    ),
  ));
}

String asset(WidgetTester tester) {
  final image = tester.widget<Image>(find.byType(Image));
  final resized = image.image as ResizeImage;
  expect(resized.width, 480); // Bound the decode even on high-density displays.
  return (resized.imageProvider as AssetImage).assetName;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'bundled light and dark transparent splash PNGs decode cleanly at 480 px',
      () async {
    for (final path in [
      AtomicSplashAssets.lightStill,
      AtomicSplashAssets.darkStill,
    ]) {
      final png = await rootBundle.load(path);
      final codec = await ui.instantiateImageCodec(png.buffer.asUint8List());
      try {
        final frame = await codec.getNextFrame();
        try {
          expect(frame.image.width, 480);
          expect(frame.image.height, 480);
          final data =
              await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
          expect(data, isNotNull);
          final bytes = data!.buffer.asUint8List();
          // Verify true transparent canvas corners (`alpha == 0`) with opaque logo strokes.
          expect(bytes[3], 0, reason: '$path should have transparent corners');
          var hasOpaque = false;
          for (var i = 3; i < bytes.length; i += 4) {
            if (bytes[i] == 255) {
              hasOpaque = true;
              break;
            }
          }
          expect(hasOpaque, isTrue, reason: path);
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
  });

  test('bundles transparent theme splash PNGs without retired spin GIFs',
      () async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    expect(
        manifest.listAssets(),
        containsAll(
            [AtomicSplashAssets.lightStill, AtomicSplashAssets.darkStill]));
    expect(
        manifest.listAssets(),
        isNot(
            contains('assets/new-atomic-icons/gif/atomic-spin-on-light.gif')));
    expect(manifest.listAssets(),
        isNot(contains('assets/new-atomic-icons/gif/atomic-spin-on-dark.gif')));
  });

  testWidgets('static mark exposes its accessible Atomic Notes image label',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    expect(find.bySemanticsLabel('Atomic Notes'), findsOneWidget);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'uses the transparent light/dark artwork matching actual theme brightness',
      (tester) async {
    for (final brightness in Brightness.values) {
      await open(tester, brightness: brightness);
      expect(
          asset(tester),
          brightness == Brightness.dark
              ? AtomicSplashAssets.darkStill
              : AtomicSplashAssets.lightStill);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion uses the same static theme artwork',
      (tester) async {
    for (final brightness in Brightness.values) {
      await open(tester, brightness: brightness, reducedMotion: true);
      expect(
          asset(tester),
          brightness == Brightness.dark
              ? AtomicSplashAssets.darkStill
              : AtomicSplashAssets.lightStill);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('inactive ticker keeps the static artwork', (tester) async {
    await open(tester, active: false);
    expect(asset(tester), AtomicSplashAssets.lightStill);
    await open(tester);
    expect(asset(tester), AtomicSplashAssets.lightStill);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('background lifecycle and resume keep the static artwork',
      (tester) async {
    await open(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(asset(tester), AtomicSplashAssets.lightStill);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(asset(tester), AtomicSplashAssets.lightStill);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a covered route keeps only the still artwork', (tester) async {
    final navigation = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigation,
      home: const Scaffold(body: AtomicSplashMark()),
    ));
    navigation.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('Next screen')),
    ));
    await tester.pumpAndSettle();
    final image = tester.widget<Image>(find.byType(Image, skipOffstage: false));
    final source = (image.image as ResizeImage).imageProvider as AssetImage;
    expect(source.assetName, AtomicSplashAssets.lightStill);
    await tester.pumpWidget(const SizedBox());
  });
}
