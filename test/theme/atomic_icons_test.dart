import 'dart:io';
import 'dart:ui' as ui;

import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/ui/buttons/atomic_fab.dart';
import 'package:atomic_notes/ui/buttons/atomic_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/themed.dart';

Map<String, int> _sfntTables(ByteData data) {
  final numTables = data.getUint16(4);
  final tables = <String, int>{};
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + i * 16;
    final tag = String.fromCharCodes(
        [for (var j = 0; j < 4; j++) data.getUint8(rec + j)]);
    tables[tag] = data.getUint32(rec + 8);
  }
  return tables;
}

/// Checks `head.flags` bit 1 (`lsb == 0` origin rule) and that every non-empty
/// glyph's `hmtx.lsb` matches its `glyf.xMin` so FreeType/Skia do not shift
/// centered glyphs flush left inside their em square.
List<String> _mismatchedHorizontalMetrics(String path) {
  final data = ByteData.sublistView(File(path).readAsBytesSync());
  final tables = _sfntTables(data);
  final head = tables['head']!;
  final hhea = tables['hhea']!;
  final maxp = tables['maxp']!;
  final hmtx = tables['hmtx']!;
  final loca = tables['loca']!;
  final glyf = tables['glyf']!;

  final errors = <String>[];
  final headFlags = data.getUint16(head + 16);
  if ((headFlags & 0x0002) == 0) {
    errors.add('head.flags=0x${headFlags.toRadixString(16)} missing bit 1');
  }

  final numGlyphs = data.getUint16(maxp + 4);
  final numHMetrics = data.getUint16(hhea + 34);
  final indexToLocFormat = data.getInt16(head + 50);

  int glyphOffset(int gid) => indexToLocFormat == 0
      ? data.getUint16(loca + gid * 2) * 2
      : data.getUint32(loca + gid * 4);

  for (var gid = 0; gid < numGlyphs; gid++) {
    final start = glyphOffset(gid);
    final end = glyphOffset(gid + 1);
    if (start == end) continue;
    final xMin = data.getInt16(glyf + start + 2);
    final lsb = gid < numHMetrics
        ? data.getInt16(hmtx + gid * 4 + 2)
        : data.getInt16(hmtx + numHMetrics * 4 + (gid - numHMetrics) * 2);
    if (lsb != xMin) {
      errors.add('gid $gid: hmtx.lsb=$lsb != glyf.xMin=$xMin');
    }
  }
  return errors;
}

Future<({double dx, double dy})> _measureCircleGlyphOffset(
  WidgetTester tester,
  Key boundaryKey, {
  required bool brightGlyphOnDarkCircle,
}) async {
  final image = await captureImage(tester.element(find.byKey(boundaryKey)));
  final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final bytes = raw!.buffer.asUint8List();
  final w = image.width;
  final h = image.height;
  var cxMin = w, cxMax = -1, cyMin = h, cyMax = -1;
  var gxMin = w, gxMax = -1, gyMin = h, gyMax = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 4;
      final r = bytes[idx];
      final g = bytes[idx + 1];
      final b = bytes[idx + 2];
      final luma = (r + g + b) / 3.0;
      if (brightGlyphOnDarkCircle) {
        if (luma > 10) {
          if (x < cxMin) cxMin = x;
          if (x > cxMax) cxMax = x;
          if (y < cyMin) cyMin = y;
          if (y > cyMax) cyMax = y;
        }
        if (luma > 140) {
          if (x < gxMin) gxMin = x;
          if (x > gxMax) gxMax = x;
          if (y < gyMin) gyMin = y;
          if (y > gyMax) gyMax = y;
        }
      } else {
        // Accent orange circle (r > 180) with dark glyph inside the core.
        if (r > 180 && g > 50) {
          if (x < cxMin) cxMin = x;
          if (x > cxMax) cxMax = x;
          if (y < cyMin) cyMin = y;
          if (y > cyMax) cyMax = y;
        }
        if (r < 50 &&
            x > w ~/ 4 &&
            x < (w * 3) ~/ 4 &&
            y > h ~/ 4 &&
            y < (h * 3) ~/ 4) {
          if (x < gxMin) gxMin = x;
          if (x > gxMax) gxMax = x;
          if (y < gyMin) gyMin = y;
          if (y > gyMax) gyMax = y;
        }
      }
    }
  }
  expect(cxMax, greaterThan(cxMin), reason: 'circle not found');
  expect(gxMax, greaterThan(gxMin), reason: 'glyph ink not found');
  return (
    dx: (gxMin + gxMax) / 2.0 - (cxMin + cxMax) / 2.0,
    dy: (gyMin + gyMax) / 2.0 - (cyMin + cyMax) / 2.0,
  );
}

/// Code points a TrueType font maps to a real glyph, read from its `cmap`
/// table (formats 4 and 12). Offline, so CI needs no network to check that the
/// generated `atomic_icons.dart` matches the committed fonts.
Set<int> mappedCodePoints(String path) {
  final data = ByteData.sublistView(File(path).readAsBytesSync());
  final numTables = data.getUint16(4);
  int? cmap;
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + i * 16;
    final tag = String.fromCharCodes(
        [for (var j = 0; j < 4; j++) data.getUint8(rec + j)]);
    if (tag == 'cmap') cmap = data.getUint32(rec + 8);
  }
  if (cmap == null) throw StateError('no cmap table in $path');

  final points = <int>{};
  final subtables = data.getUint16(cmap + 2);
  for (var i = 0; i < subtables; i++) {
    final sub = cmap + data.getUint32(cmap + 4 + i * 8 + 4);
    final format = data.getUint16(sub);
    if (format == 4) {
      final segCount = data.getUint16(sub + 6) ~/ 2;
      final ends = sub + 14;
      final starts = ends + segCount * 2 + 2;
      final deltas = starts + segCount * 2;
      final ranges = deltas + segCount * 2;
      for (var s = 0; s < segCount; s++) {
        final end = data.getUint16(ends + s * 2);
        final start = data.getUint16(starts + s * 2);
        final delta = data.getInt16(deltas + s * 2);
        final rangeOffset = data.getUint16(ranges + s * 2);
        if (start == 0xFFFF) continue;
        for (var c = start; c <= end; c++) {
          int glyph;
          if (rangeOffset == 0) {
            glyph = (c + delta) & 0xFFFF;
          } else {
            final at = ranges + s * 2 + rangeOffset + (c - start) * 2;
            final g = data.getUint16(at);
            glyph = g == 0 ? 0 : (g + delta) & 0xFFFF;
          }
          if (glyph != 0) points.add(c);
        }
      }
    } else if (format == 12) {
      final groups = data.getUint32(sub + 12);
      for (var g = 0; g < groups; g++) {
        final rec = sub + 16 + g * 12;
        final start = data.getUint32(rec);
        final end = data.getUint32(rec + 4);
        final glyph = data.getUint32(rec + 8);
        for (var c = start; c <= end; c++) {
          if (glyph + (c - start) != 0) points.add(c);
        }
      }
    }
  }
  return points;
}

void main() {
  final source = File('lib/theme/atomic_icons.dart').readAsStringSync();
  final pattern = RegExp(
      r'IconData\(\s*0x([0-9a-fA-F]+),\s*fontFamily:\s*(fontFamily|filledFontFamily)');
  final outline = <int>[];
  final filled = <int>[];
  for (final m in pattern.allMatches(source)) {
    final cp = int.parse(m.group(1)!, radix: 16);
    (m.group(2) == 'fontFamily' ? outline : filled).add(cp);
  }

  test('the generated file declares the 92 canvas glyphs', () {
    expect(outline.length + filled.length, 92);
  });

  test('code points are unique within each font', () {
    expect(outline.toSet().length, outline.length);
    expect(filled.toSet().length, filled.length);
  });

  test('every outline icon has a glyph in AtomicIcons.ttf', () {
    final mapped = mappedCodePoints('assets/fonts/AtomicIcons.ttf');
    final missing = outline.where((c) => !mapped.contains(c)).toList();
    expect(missing, isEmpty,
        reason: missing.map((c) => c.toRadixString(16)).join(', '));
  });

  test('every filled icon has a glyph in AtomicIconsFilled.ttf', () {
    final mapped = mappedCodePoints('assets/fonts/AtomicIconsFilled.ttf');
    final missing = filled.where((c) => !mapped.contains(c)).toList();
    expect(missing, isEmpty,
        reason: missing.map((c) => c.toRadixString(16)).join(', '));
  });

  test('declared fonts exist and licences ship with them; no Satoshi', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final assets = RegExp(r'asset:\s*(assets/fonts/\S+)')
        .allMatches(pubspec)
        .map((m) => m.group(1)!)
        .toList();
    expect(assets, isNotEmpty);
    for (final asset in assets) {
      expect(File(asset).existsSync(), isTrue, reason: asset);
    }
    for (final family in ['Figtree', 'AtomicIcons', 'AtomicIconsFilled']) {
      expect(pubspec, contains('family: $family'));
    }
    expect(File('assets/fonts/Figtree-OFL.txt').existsSync(), isTrue);
    expect(File('assets/fonts/AtomicIcons-LICENSE.txt').existsSync(), isTrue);
    final satoshi = Directory('assets/fonts')
        .listSync()
        .where((f) => f.path.toLowerCase().contains('satoshi'));
    expect(satoshi, isEmpty);
  });

  test('icon fonts set left-sidebearing origin flag and hmtx.lsb == glyf.xMin',
      () {
    for (final path in [
      'assets/fonts/AtomicIcons.ttf',
      'assets/fonts/AtomicIconsFilled.ttf',
    ]) {
      expect(_mismatchedHorizontalMetrics(path), isEmpty, reason: path);
    }
  });

  testWidgets('symmetric glyphs render centered inside circular icon controls',
      (tester) async {
    await tester.runAsync(() async {
      for (final pair in [
        (AtomicIcons.fontFamily, 'assets/fonts/AtomicIcons.ttf'),
        (AtomicIcons.filledFontFamily, 'assets/fonts/AtomicIconsFilled.ttf'),
      ]) {
        final bytes = File(pair.$2).readAsBytesSync();
        final loader = FontLoader(pair.$1)
          ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
        await loader.load();
      }
    });

    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(400, 600);
    addTearDown(tester.view.reset);

    final circleControls = <(String, GlobalKey, Widget, bool)>[
      (
        'x',
        GlobalKey(),
        AtomicIconButton(
            icon: AtomicIcons.x, tooltip: 'Close', onPressed: () {}),
        true,
      ),
      (
        'arrowLeft',
        GlobalKey(),
        AtomicIconButton(
            icon: AtomicIcons.arrowLeft, tooltip: 'Back', onPressed: () {}),
        true,
      ),
      (
        'bell',
        GlobalKey(),
        AtomicIconButton(
            icon: AtomicIcons.bell, tooltip: 'Notifications', onPressed: () {}),
        true,
      ),
      (
        'dots',
        GlobalKey(),
        AtomicIconButton(
            icon: AtomicIcons.dots, tooltip: 'More', onPressed: () {}),
        true,
      ),
      (
        'sort',
        GlobalKey(),
        AtomicIconButton(
            icon: AtomicIcons.adjustmentsHorizontal,
            tooltip: 'Sort',
            onPressed: () {}),
        true,
      ),
      (
        'letterT',
        GlobalKey(),
        AtomicIconButton(
            icon: AtomicIcons.letterT, tooltip: 'Text', onPressed: () {}),
        true,
      ),
      (
        'trash40',
        GlobalKey(),
        Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(
              color: Color(0xFF242426), shape: BoxShape.circle),
          child: const Icon(AtomicIcons.trash, size: 20, color: Colors.white),
        ),
        true,
      ),
      (
        'lock40',
        GlobalKey(),
        Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(
              color: Color(0xFF242426), shape: BoxShape.circle),
          child: const Icon(AtomicIcons.lock, size: 20, color: Colors.white),
        ),
        true,
      ),
      (
        'starFilled',
        GlobalKey(),
        AtomicIconButton(
          icon: AtomicIcons.star,
          toggledIcon: AtomicIcons.starFilled,
          toggled: true,
          tooltip: 'Important',
          onPressed: () {},
        ),
        false,
      ),
      (
        'fab+',
        GlobalKey(),
        AtomicFab(onPressed: () {}),
        false,
      ),
    ];

    await pumpThemed(
      tester,
      Center(
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final control in circleControls)
              RepaintBoundary(key: control.$2, child: control.$3),
          ],
        ),
      ),
      theme: AtomicTheme.dark,
    );
    await tester.pumpAndSettle();

    final offsets = await tester.runAsync(() async => [
          for (final control in circleControls)
            (
              control.$1,
              await _measureCircleGlyphOffset(
                tester,
                control.$2,
                brightGlyphOnDarkCircle: control.$4,
              ),
            ),
        ]);
    for (final item in offsets!) {
      expect(item.$2.dx.abs(), lessThanOrEqualTo(1.0),
          reason: '${item.$1} horizontal offset dx=${item.$2.dx}');
      expect(item.$2.dy.abs(), lessThanOrEqualTo(2.0),
          reason: '${item.$1} vertical offset dy=${item.$2.dy}');
    }
  });
}
