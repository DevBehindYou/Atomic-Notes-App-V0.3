import 'package:atomic_notes/page/endpage/developer_about_page.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/ui/headers/page_header.dart';
import 'package:atomic_notes/ui/rows/settings_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(
  WidgetTester tester, {
  Future<bool> Function(String url)? openUrl,
  ThemeData? theme,
  double width = 412,
  double height = 915,
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
  bool disableAnimations = false,
  bool settle = true,
}) async {
  tester.view.physicalSize = Size(width * 3, height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: theme ?? AtomicTheme.light,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: disableAnimations,
      ),
      child: Directionality(textDirection: direction, child: child!),
    ),
    home: DeveloperAboutPage(openUrl: openUrl),
  ));
  if (settle) await tester.pumpAndSettle();
}

Future<void> _scrollToEnd(WidgetTester tester) async {
  final position =
      tester.state<ScrollableState>(find.byType(Scrollable).last).position;
  for (var i = 0; i < 60 && position.pixels < position.maxScrollExtent; i++) {
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump();
    expect(tester.takeException(), isNull);
  }
  await tester.pumpAndSettle();
  expect(position.pixels, position.maxScrollExtent);
}

void main() {
  group('DeveloperAboutPage', () {
    testWidgets('shows DevBehindYou masthead, About me story, and links',
        (tester) async {
      await _pump(tester, height: 2000);
      expect(find.byType(PageTitle), findsOneWidget);
      expect(find.text('DevBehindYou'), findsOneWidget);
      expect(find.textContaining('Ashutosh'), findsNothing);
      expect(find.text('Independent Developer · Atomic Notes'), findsOneWidget);
      expect(find.text('Built by one developer, after one bad evening.'),
          findsOneWidget);
      expect(find.textContaining('So I built Atomic Notes to answer both.'),
          findsOneWidget);
      expect(
          find.text(
              'Nothing to hide still leaves plenty to protect. Write freely. Keep the key.'),
          findsOneWidget);

      final groups = tester
          .widgetList<SettingsGroup>(find.byType(SettingsGroup))
          .map((g) => g.label)
          .toList();
      expect(groups, ['About me', 'Links']);
      expect(find.text('github.com/DevBehindYou'), findsOneWidget);
      expect(find.text('atomic-notes.devbehindyou.com'), findsOneWidget);
    });

    testWidgets(
        'uses animated worker GIF normally and static PNG under reduced motion',
        (tester) async {
      await _pump(tester);
      final masthead = find.byKey(const ValueKey('developer-masthead'));
      Image img() => tester.widget<Image>(
          find.descendant(of: masthead, matching: find.byType(Image)));
      expect(
          (img().image as ResizeImage).imageProvider,
          isA<AssetImage>().having((a) => a.assetName, 'assetName',
              DeveloperAboutPage.animatedWorkerAsset));

      await _pump(tester, disableAnimations: true);
      expect(
          (img().image as ResizeImage).imageProvider,
          isA<AssetImage>().having((a) => a.assetName, 'assetName',
              DeveloperAboutPage.staticWorkerAsset));
    });

    testWidgets('GitHub and Website rows open the expected URLs',
        (tester) async {
      final opened = <String>[];
      await _pump(
        tester,
        openUrl: (url) async {
          opened.add(url);
          return true;
        },
      );
      final scrollable = find.byType(Scrollable).last;
      final github = find.byKey(const ValueKey('developer-github'));
      await tester.scrollUntilVisible(github, 300, scrollable: scrollable);
      await tester.ensureVisible(github);
      await tester.pumpAndSettle();
      await tester.tap(github);
      await tester.pumpAndSettle();

      final website = find.byKey(const ValueKey('developer-website'));
      await tester.scrollUntilVisible(website, 300, scrollable: scrollable);
      await tester.ensureVisible(website);
      await tester.pumpAndSettle();
      await tester.tap(website);
      await tester.pumpAndSettle();

      expect(opened, [
        'https://github.com/DevBehindYou',
        'https://atomic-notes.devbehindyou.com',
      ]);
    });

    testWidgets('shows an error snackbar if the browser cannot open a link',
        (tester) async {
      await _pump(tester, openUrl: (_) async => false);
      final github = find.byKey(const ValueKey('developer-github'));
      await tester.scrollUntilVisible(
        github,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(github);
      await tester.pumpAndSettle();
      await tester.tap(github);
      await tester.pumpAndSettle();

      expect(
        find.text(
            "Couldn't open the browser. Visit https://github.com/DevBehindYou"),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'the collapsed header title shows once the large one scrolls away',
        (tester) async {
      await _pump(tester, height: 600);
      AtomicPageHeader header() =>
          tester.widget<AtomicPageHeader>(find.byType(AtomicPageHeader));
      expect(header().title, DeveloperAboutPage.title);
      expect(header().showTitle, isFalse);

      await tester.drag(find.byType(ListView), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(header().showTitle, isTrue);
    });

    for (final (name, theme) in [
      ('light', AtomicTheme.light),
      ('dark', AtomicTheme.dark),
    ]) {
      for (final direction in TextDirection.values) {
        testWidgets(
            'fits 320 dp at 2.0 text ($name, ${direction.name}) down to links',
            (tester) async {
          await _pump(
            tester,
            theme: theme,
            width: 320,
            height: 640,
            textScale: 2,
            direction: direction,
          );
          expect(tester.takeException(), isNull);
          await _scrollToEnd(tester);
          expect(find.text('atomic-notes.devbehindyou.com'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets(
        'targets meet 48 dp and screen readers hear headings, image, and links',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, height: 2000);
      for (final finder in [
        find.byTooltip('Back'),
        find.byKey(const ValueKey('developer-github')),
        find.byKey(const ValueKey('developer-website')),
      ]) {
        final size = tester.getSize(finder);
        expect(size.height, greaterThanOrEqualTo(48));
        expect(size.width, greaterThanOrEqualTo(48));
      }
      for (final heading in [
        'Developer',
        'DevBehindYou',
        'About me',
        'Built by one developer, after one bad evening.',
        'Links',
      ]) {
        expect(
          tester.getSemantics(find.descendant(
              of: find.byType(ListView), matching: find.text(heading))),
          isSemantics(isHeader: true),
          reason: heading,
        );
      }
      expect(
        find.bySemanticsLabel('DevBehindYou worker mascot'),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('developer-github'))),
        isSemantics(
          isButton: true,
          label: 'GitHub. github.com/DevBehindYou',
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('developer-website'))),
        isSemantics(
          isButton: true,
          label: 'Website. atomic-notes.devbehindyou.com',
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets(
        'reduced motion renders everything at once without running animations',
        (tester) async {
      await _pump(tester, disableAnimations: true, settle: false);
      await tester.pump();
      final fades = tester.widgetList<FadeTransition>(find.ancestor(
          of: find.text('DevBehindYou'),
          matching: find.byType(FadeTransition)));
      expect(fades, isNotEmpty);
      for (final fade in fades) {
        expect(fade.opacity.value, 1);
      }
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
