import 'dart:io';

import 'package:atomic_notes/appearance/appearance_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// M9 legacy-absence check: ensures retired theme bridges, static token
/// statics, obsolete font families, and removed packages never re-enter source
/// or tests. Exposed here so both repo scans and the negative control share the
/// exact predicate.
List<String> findLegacyViolations(
  String source, {
  bool stripComments = false,
}) {
  final text = stripComments ? stripDartComments(source) : source;
  final hits = <String>[];
  final rules = <String, RegExp>{
    'app_theme.dart': RegExp(r'\bapp_theme\.dart\b'),
    'app_tokens.dart': RegExp(r'\bapp_tokens\.dart\b'),
    'editorial.dart': RegExp(r'\beditorial\.dart\b'),
    'AppTheme': RegExp(r'\bAppTheme\b'),
    'AppColors': RegExp(r'\bAppColors\b'),
    'AppType': RegExp(r'\bAppType\b'),
    'AppSpace': RegExp(r'\bAppSpace\b'),
    'AppRadius': RegExp(r'\bAppRadius\b'),
    'AppStroke': RegExp(r'\bAppStroke\b'),
    'AppFonts': RegExp(r'\bAppFonts\b'),
    'AppText': RegExp(r'\bAppText\b'),
    'BebasNeue': RegExp(r'\bBebasNeue\b'),
    'HankenGrotesk': RegExp(r'\bHankenGrotesk\b'),
    'package:google_nav_bar': RegExp(r'package:google_nav_bar\b'),
    'package:cupertino_icons': RegExp(r'package:cupertino_icons\b'),
  };
  for (final entry in rules.entries) {
    if (entry.value.hasMatch(text)) {
      hits.add(entry.key);
    }
  }
  return hits;
}

/// Removes `//` line comments and nested/flat `/* ... */` block comments while
/// keeping string literals intact so documented historical hex comments in
/// tests do not mask real code imports or token calls.
String stripDartComments(String source) {
  final out = StringBuffer();
  var i = 0;
  final n = source.length;
  var inSingle = false;
  var inDouble = false;
  var rawString = false;
  var blockDepth = 0;

  while (i < n) {
    final c = source[i];
    final next = i + 1 < n ? source[i + 1] : '';

    if (blockDepth > 0) {
      if (c == '/' && next == '*') {
        blockDepth++;
        i += 2;
      } else if (c == '*' && next == '/') {
        blockDepth--;
        i += 2;
      } else {
        if (c == '\n') out.write('\n');
        i++;
      }
      continue;
    }

    if (inSingle) {
      out.write(c);
      if (!rawString && c == '\\' && i + 1 < n) {
        out.write(next);
        i += 2;
        continue;
      }
      if (c == '\'') {
        inSingle = false;
        rawString = false;
      }
      i++;
      continue;
    }

    if (inDouble) {
      out.write(c);
      if (!rawString && c == '\\' && i + 1 < n) {
        out.write(next);
        i += 2;
        continue;
      }
      if (c == '"') {
        inDouble = false;
        rawString = false;
      }
      i++;
      continue;
    }

    if (c == '/' && next == '/') {
      while (i < n && source[i] != '\n') {
        i++;
      }
      continue;
    }
    if (c == '/' && next == '*') {
      blockDepth = 1;
      i += 2;
      continue;
    }
    if (c == 'r' && (next == '\'' || next == '"')) {
      rawString = true;
      if (next == '\'') {
        inSingle = true;
      } else {
        inDouble = true;
      }
      out.write(c);
      out.write(next);
      i += 2;
      continue;
    }
    if (c == '\'') {
      inSingle = true;
      out.write(c);
      i++;
      continue;
    }
    if (c == '"') {
      inDouble = true;
      out.write(c);
      i++;
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

List<File> _dartFiles(String root) => Directory(root)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .toList()
  ..sort((a, b) => a.path.compareTo(b.path));

void main() {
  test('retired theme libraries and legacy font files are absent', () {
    for (final path in [
      'lib/theme/app_theme.dart',
      'lib/theme/app_tokens.dart',
      'lib/theme/editorial.dart',
      'assets/fonts/BebasNeue-Regular.ttf',
      'assets/fonts/HankenGrotesk-Regular.ttf',
      'assets/fonts/HankenGrotesk-Medium.ttf',
      'assets/fonts/HankenGrotesk-Bold.ttf',
    ]) {
      expect(File(path).existsSync(), isFalse, reason: path);
    }

    for (final retained in [
      'assets/fonts/JetBrainsMono-Regular.ttf',
      'assets/fonts/JetBrainsMono-Medium.ttf',
      'assets/fonts/Figtree-Light.ttf',
      'assets/fonts/Figtree-Regular.ttf',
      'assets/fonts/Figtree-Italic.ttf',
      'assets/fonts/Figtree-Medium.ttf',
      'assets/fonts/Figtree-SemiBold.ttf',
      'assets/fonts/Figtree-Bold.ttf',
      'assets/fonts/Figtree-OFL.txt',
      'assets/fonts/AtomicIcons.ttf',
      'assets/fonts/AtomicIconsFilled.ttf',
      'assets/fonts/AtomicIcons-LICENSE.txt',
    ]) {
      expect(File(retained).existsSync(), isTrue, reason: retained);
    }
  });

  test('pubspec.yaml omits retired fonts/packages and keeps retained ones', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final retired in [
      'BebasNeue',
      'HankenGrotesk',
      'google_nav_bar',
      'cupertino_icons',
    ]) {
      expect(pubspec, isNot(contains(retired)), reason: retired);
    }
    for (final retained in [
      'JetBrainsMono',
      'Figtree',
      'AtomicIcons',
      'AtomicIconsFilled',
      'flutter_svg',
    ]) {
      expect(pubspec, contains(retained), reason: retained);
    }
  });

  test('kAtomicThemeSwitchingEnabled is true after M9', () {
    expect(kAtomicThemeSwitchingEnabled, isTrue);
  });

  test('zero legacy imports, tokens, or obsolete fonts exist under lib/', () {
    for (final file in _dartFiles('lib')) {
      final path = file.path.replaceAll('\\', '/');
      final hits = findLegacyViolations(file.readAsStringSync());
      expect(hits, isEmpty, reason: '$path matched $hits');
    }
  });

  test('zero legacy imports or code tokens exist under test/', () {
    for (final file in _dartFiles('test')) {
      final path = file.path.replaceAll('\\', '/');
      if (path == 'test/theme/legacy_imports_test.dart') continue;
      final hits = findLegacyViolations(
        file.readAsStringSync(),
        stripComments: true,
      );
      expect(hits, isEmpty, reason: '$path matched $hits');
    }
  });

  test('negative control rejects reintroduced legacy imports and tokens', () {
    final forbiddenSamples = <String, String>{
      'app_tokens import':
          "import 'package:atomic_notes/theme/app_tokens.dart';\nclass X {}",
      'app_theme import':
          "import 'package:atomic_notes/theme/app_theme.dart';\nclass X {}",
      'editorial import':
          "import 'package:atomic_notes/theme/editorial.dart';\nclass X {}",
      'AppColors token': 'final c = AppColors.ink;',
      'AppType token': 'final t = AppType.bodyMd;',
      'AppTheme token': 'final theme = AppTheme.light;',
      'BebasNeue string': "const family = 'BebasNeue';",
      'HankenGrotesk string': "const family = 'HankenGrotesk';",
    };

    for (final entry in forbiddenSamples.entries) {
      expect(
        findLegacyViolations(entry.value),
        isNotEmpty,
        reason: 'negative control failed to reject ${entry.key}',
      );
    }
  });
}
