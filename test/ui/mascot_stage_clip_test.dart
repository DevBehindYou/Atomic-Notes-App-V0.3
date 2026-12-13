import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:atomic_notes/mascot/mascot_preferences.dart';
import 'package:atomic_notes/mascot/mascot_runtime.dart';
import 'package:atomic_notes/mascot/mascot_view.dart';
import 'package:atomic_notes/page/home_page.dart';
import 'package:atomic_notes/state/notes/notes_bloc.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/ui/mascot/mascot_stage.dart';
import 'package:atomic_notes/utility/component/atomic_brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_notes_source.dart';
import '../support/themed.dart';

class _InMemoryStore implements MascotPreferencesStore {
  @override
  Future<MascotPreferenceRead> read() async =>
      const MascotPreferenceRead.missing();

  @override
  Future<void> write(MascotPreferences value) async {}
}

Future<(ui.Image, ByteData)> _captureBoundary(
    WidgetTester tester, Finder boundary) async {
  final render = tester.renderObject<RenderRepaintBoundary>(boundary);
  late ui.Image image;
  ByteData? rgba;
  await tester.runAsync(() async {
    image = await render.toImage(pixelRatio: 1.0);
    rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  });
  return (image, rgba!);
}

Color _pixelAt(ByteData data, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return Color.fromARGB(
    data.getUint8(offset + 3),
    data.getUint8(offset),
    data.getUint8(offset + 1),
    data.getUint8(offset + 2),
  );
}

void main() {
  testWidgets(
      'MascotStage clips overflowing square art to the concentric circle in both themes',
      (tester) async {
    const boundaryKey = ValueKey('stage-boundary');
    for (final entry in atomicThemes.entries) {
      final theme = entry.value;
      final c = theme.extension<AtomicColors>()!;
      await pumpThemed(
        tester,
        Center(
          child: RepaintBoundary(
            key: boundaryKey,
            child: ColoredBox(
              color: c.surface,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: MascotStage(
                  size: 84,
                  child: ColoredBox(
                    color: Color(0xFFF4F4F2),
                    child: SizedBox.square(dimension: 72),
                  ),
                ),
              ),
            ),
          ),
        ),
        theme: theme,
      );

      final (image, bytes) =
          await _captureBoundary(tester, find.byKey(boundaryKey));
      expect(image.width, 100);
      expect(image.height, 100);

      // Corners inside the 84x84 stage bounding box outside r=42 remain surface.
      for (final pt in const [
        Offset(12, 12),
        Offset(88, 12),
        Offset(12, 88),
        Offset(88, 88),
      ]) {
        expect(
          _pixelAt(bytes, image.width, pt.dx.toInt(), pt.dy.toInt()),
          c.surface,
          reason: '${entry.key} corner $pt leaked mascot art/stage',
        );
      }

      // Outer 6 dp circular ring at both cardinal and 45 deg diagonal radii
      // stays mascotStage grey, never #F4F4F2.
      for (final pt in const [
        Offset(50, 11),
        Offset(50, 89),
        Offset(11, 50),
        Offset(89, 50),
        Offset(22, 22),
        Offset(78, 78),
      ]) {
        expect(
          _pixelAt(bytes, image.width, pt.dx.toInt(), pt.dy.toInt()),
          c.mascotStage,
          reason: '${entry.key} ring point $pt missing concentric mascotStage',
        );
      }

      // Inner circle at cardinal & 45 deg radii (r=33) stays #F4F4F2.
      for (final pt in const [
        Offset(50, 17),
        Offset(50, 83),
        Offset(17, 50),
        Offset(83, 50),
        Offset(27, 27),
        Offset(73, 73),
      ]) {
        expect(
          _pixelAt(bytes, image.width, pt.dx.toInt(), pt.dy.toInt()),
          const Color(0xFFF4F4F2),
          reason: '${entry.key} inner disc $pt should not show flat bevel',
        );
      }
      image.dispose();
    }
  });

  testWidgets(
      'interactive DevBehindYouMascot keeps circular disc without 2dp chord flattening',
      (tester) async {
    const boundaryKey = ValueKey('interactive-stage-boundary');
    final c = AtomicTheme.dark.extension<AtomicColors>()!;
    await pumpThemed(
      tester,
      Center(
        child: MascotScope(
          preferencesStore: _InMemoryStore(),
          child: RepaintBoundary(
            key: boundaryKey,
            child: ColoredBox(
              color: c.surface,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: MascotStage(
                  size: 84,
                  child: DevBehindYouMascot(
                    size: 72,
                    interactive: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      theme: AtomicTheme.dark,
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final (image, bytes) =
        await _captureBoundary(tester, find.byKey(boundaryKey));
    for (final pt in const [Offset(12, 12), Offset(88, 88)]) {
      expect(_pixelAt(bytes, image.width, pt.dx.toInt(), pt.dy.toInt()),
          c.surface);
    }
    // Check r=35 along cardinals (was previously transparent/border at r=34..36):
    // must NOT be mascotStage (#E5E5E5).
    for (final pt in const [
      Offset(50, 15),
      Offset(50, 85),
      Offset(15, 50),
      Offset(85, 50),
    ]) {
      expect(_pixelAt(bytes, image.width, pt.dx.toInt(), pt.dy.toInt()),
          isNot(c.mascotStage));
    }
    // Inside r=33 along cardinals renders the GIF off-white ground (~#F4F5F1):
    // downscaled 480->72 bilinear filter stays off-white (>= 0xF0), never gray200.
    for (final pt in const [
      Offset(50, 17),
      Offset(50, 83),
      Offset(17, 50),
      Offset(83, 50),
    ]) {
      final px = _pixelAt(bytes, image.width, pt.dx.toInt(), pt.dy.toInt());
      expect(px, isNot(c.mascotStage));
      expect((px.r * 255).round(), greaterThanOrEqualTo(0xF0));
      expect((px.g * 255).round(), greaterThanOrEqualTo(0xF0));
      expect((px.b * 255).round(), greaterThanOrEqualTo(0xEF));
    }
    image.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'Home banner and empty-state mascots clip strictly to circle in dark and light',
      (tester) async {
    for (final entry in atomicThemes.entries) {
      final theme = entry.value;
      final c = theme.extension<AtomicColors>()!;
      final bloc = NotesBloc(
        source: FakeNotesSource(),
        isSyncEnabled: () => true,
        isOnline: () async => true,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
      });

      const homeKey = ValueKey('home-boundary');
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: MascotScope(
            preferencesStore: _InMemoryStore(),
            child: BlocProvider<NotesBloc>.value(
              value: bloc,
              child: const RepaintBoundary(
                key: homeKey,
                child: HomePage(),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final stageFinder = find.byKey(const ValueKey('home-mascot-stage'));
      expect(find.descendant(of: stageFinder, matching: find.byType(ClipOval)),
          findsWidgets);
      expect(find.descendant(of: stageFinder, matching: find.byType(ClipRect)),
          findsNothing);

      final emptyFinder = find.byKey(const ValueKey('home-empty-first-note'));
      expect(emptyFinder, findsOneWidget);
      expect(find.descendant(of: emptyFinder, matching: find.byType(ClipOval)),
          findsWidgets);
      expect(find.descendant(of: emptyFinder, matching: find.byType(ClipRect)),
          findsNothing);

      final views = tester.widgetList<MascotView>(find.byType(MascotView));
      expect(views, hasLength(2));

      final (image, bytes) =
          await _captureBoundary(tester, find.byKey(homeKey));

      // Check the 4 outer corners of the 84x84 home-mascot-stage box stay surface:
      final stageRect = tester.getRect(stageFinder);
      for (final corner in [
        Offset(stageRect.left + 4, stageRect.top + 4),
        Offset(stageRect.right - 4, stageRect.top + 4),
        Offset(stageRect.left + 4, stageRect.bottom - 4),
        Offset(stageRect.right - 4, stageRect.bottom - 4),
      ]) {
        expect(
          _pixelAt(bytes, image.width, corner.dx.round(), corner.dy.round()),
          c.surface,
          reason: '${entry.key} Home strip corner $corner overflowed',
        );
      }

      // Check the 4 outer corners of the 96x96 empty-state stage stay canvas:
      final emptyStageRect = tester.getRect(
          find.descendant(of: emptyFinder, matching: find.byType(MascotStage)));
      for (final corner in [
        Offset(emptyStageRect.left + 4, emptyStageRect.top + 4),
        Offset(emptyStageRect.right - 4, emptyStageRect.top + 4),
        Offset(emptyStageRect.left + 4, emptyStageRect.bottom - 4),
        Offset(emptyStageRect.right - 4, emptyStageRect.bottom - 4),
      ]) {
        expect(
          _pixelAt(bytes, image.width, corner.dx.round(), corner.dy.round()),
          c.canvas,
          reason: '${entry.key} EmptyState corner $corner overflowed',
        );
      }

      image.dispose();
    }
  });

  testWidgets(
      'Home mascot shows circular focus ring under traditional keyboard focus',
      (tester) async {
    final prevStrategy = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = prevStrategy);

    final bloc = NotesBloc(
      source: FakeNotesSource(),
      isSyncEnabled: () => true,
      isOnline: () async => true,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await bloc.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AtomicTheme.dark,
        home: BlocProvider<NotesBloc>.value(
          value: bloc,
          child: const HomePage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final targetFinder = find.descendant(
      of: find.byKey(const ValueKey('mascot-character')),
      matching: find.byType(GestureDetector),
    );
    Focus.of(tester.element(targetFinder.first)).requestFocus();
    await tester.pump();

    final ringBox = tester.widget<DecoratedBox>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('home-mascot-stage')),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final deco = ringBox.decoration as BoxDecoration;
    expect(deco.shape, BoxShape.circle);
    expect(deco.border?.top.color,
        AtomicTheme.dark.extension<AtomicColors>()!.focus);
  });
}
