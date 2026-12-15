import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:atomic_notes/mascot/mascot_asset_resolver.dart';
import 'package:atomic_notes/mascot/mascot_catalog.dart';
import 'package:atomic_notes/mascot/mascot_frame_source.dart';
import 'package:atomic_notes/mascot/mascot_view.dart';

class Resolver implements MascotAssetResolver {
  @override
  Future<MascotAssetLease> openVerifiedClip(MascotClip clip) async =>
      throw StateError('unused');
}

class Source implements MascotFrameSource {
  int opens = 0;
  @override
  Future<MascotFrameSession> open(MascotClip clip, int pixels) async {
    opens++;
    throw StateError('bad');
  }
}

class _Frames implements MascotFrameSource, MascotFrameSession {
  final drawn = <OwnedMascotFrame>[];
  bool fail = false;

  @override
  Future<MascotFrameSession> open(MascotClip clip, int pixels) async {
    if (fail) throw StateError('offline');
    return this;
  }

  @override
  int get frameCount => 3;

  @override
  Future<OwnedMascotFrame> nextFrame() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(2, 2);
    picture.dispose();
    drawn.add(OwnedMascotFrame(image, const Duration(milliseconds: 50)));
    return drawn.last;
  }

  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('steady playback rebuilds only the image builder',
      (tester) async {
    final frames = _Frames();
    await tester.pumpWidget(MaterialApp(
        home: MascotView(
            mascot: MascotCatalog.defaultMascot,
            resolver: Resolver(),
            frameSource: frames)));
    await tester.pump();
    final mascot = find.byType(MascotView);
    final backdrop =
        find.descendant(of: mascot, matching: find.byType(ColoredBox));
    final initialBackdrop = tester.widget(backdrop);
    final builders = tester
        .elementList(
            find.descendant(of: mascot, matching: find.byType(AnimatedBuilder)))
        .toSet();
    final previous = debugOnRebuildDirtyWidget;
    var rebuilds = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previous?.call(element, builtOnce);
      if (builders.contains(element)) rebuilds++;
    };
    try {
      for (var i = 1; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump();
        expect(tester.widget<RawImage>(find.byType(RawImage)).image,
            same(frames.drawn[i].image));
      }
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    expect(rebuilds, 2);
    expect(tester.widget(backdrop), same(initialBackdrop));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('clip playback keeps its controls and refreshes on parent edits',
      (tester) async {
    final frames = _Frames();
    final resolver = Resolver();
    var action = '';
    Widget view(String label) => MaterialApp(
            home: Scaffold(
                body: MascotView(
          mascot: MascotCatalog.defaultMascot,
          resolver: resolver,
          frameSource: frames,
          semanticActionLabel: label,
          onAdvance: () => action = label,
        )));

    await tester.pumpWidget(view('first'));
    await tester.pump();
    final focus = find.descendant(
        of: find.byType(MascotView),
        matching: find.byType(FocusableActionDetector));
    final controls = tester.widget(focus);
    final art = find.byType(RawImage);
    expect(tester.widget<RawImage>(art).image, same(frames.drawn.single.image));
    for (var i = 1; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(tester.widget<RawImage>(art).image, same(frames.drawn[i].image));
      expect(frames.drawn[i - 1].isDisposed, isTrue);
      expect(tester.widget(focus), same(controls));
    }
    await tester.pumpWidget(view('second'));
    expect(find.bySemanticsLabel(RegExp(', second\$')), findsOneWidget);
    await tester.tap(art);
    expect(action, 'second');
    await tester.pumpWidget(const SizedBox());
    expect(frames.drawn.every((frame) => frame.isDisposed), isTrue);
  });

  testWidgets('a replacement player clears the old failure without a tap',
      (tester) async {
    final resolver = Resolver();
    Widget view(MascotFrameSource source) => MaterialApp(
        home: MascotView(
            mascot: MascotCatalog.defaultMascot,
            resolver: resolver,
            frameSource: source));
    await tester.pumpWidget(view(Source()));
    await tester.pump();
    expect(find.byType(TextButton), findsOneWidget);
    final frames = _Frames();
    await tester.pumpWidget(view(frames));
    await tester.pump();
    expect(find.byType(TextButton), findsNothing);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image,
        same(frames.drawn.single.image));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a successful retry replaces the error with live controls',
      (tester) async {
    final frames = _Frames()..fail = true;
    await tester.pumpWidget(MaterialApp(
        home: MascotView(
            mascot: MascotCatalog.defaultMascot,
            resolver: Resolver(),
            frameSource: frames)));
    await tester.pump();
    frames.fail = false;
    await tester.tap(find.byType(TextButton));
    await tester.pump();
    await tester.pump();
    expect(find.byType(TextButton), findsNothing);
    expect(find.byType(RawImage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed artwork retains status activation on retry',
      (tester) async {
    var activations = 0;
    await tester.pumpWidget(MaterialApp(
        home: MascotView(
            mascot: MascotCatalog.defaultMascot,
            resolver: Resolver(),
            frameSource: Source(),
            semanticActionLabel: 'show sync status and change animation',
            onAdvance: () => activations++)));
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(find.byType(TextButton), findsOneWidget);
    await tester.tap(find.byType(TextButton));
    expect(activations, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'hidden route performs no decode; keyboard and tap have same action and 48 target',
      (tester) async {
    final s = Source();
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MascotView(
                mascot: MascotCatalog.defaultMascot,
                resolver: Resolver(),
                frameSource: s,
                size: 24,
                routeVisible: false,
                semanticActionLabel: 'show sync status and change animation',
                onAdvance: () => taps++))));
    await tester.pump();
    expect(s.opens, 0);
    final target = find.byType(GestureDetector);
    expect(tester.getSize(target).width, greaterThanOrEqualTo(48));
    await tester.tap(target);
    expect(taps, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(taps, 3);
    tester.semantics.tap(find.semantics.byLabel(
        '${MascotCatalog.defaultMascot.displayName}, show sync status and change animation'));
    expect(taps, 4);
    await tester.pumpWidget(const SizedBox());
  });
}
