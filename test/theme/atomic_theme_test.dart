import 'package:atomic_notes/theme/app_theme.dart';
import 'package:atomic_notes/theme/app_tokens.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/buttons/atomic_button.dart';
import 'package:atomic_notes/ui/overlays/atomic_dialog.dart';
import 'package:atomic_notes/ui/overlays/atomic_sheet.dart';
import 'package:atomic_notes/ui/overlays/atomic_snack_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/themed.dart';

void main() {
  test('both redesign themes build with their palette', () {
    final light = AtomicTheme.light;
    final dark = AtomicTheme.dark;
    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
    expect(light.extension<AtomicColors>(), same(AtomicColors.light));
    expect(dark.extension<AtomicColors>(), same(AtomicColors.dark));
    expect(light.scaffoldBackgroundColor, AtomicColors.light.canvas);
    expect(dark.scaffoldBackgroundColor, AtomicColors.dark.canvas);
  });

  test('text theme uses the static AtomicType scale coloured by the theme', () {
    for (final theme in [AtomicTheme.light, AtomicTheme.dark]) {
      final body = theme.textTheme.bodyMedium!;
      final c = theme.extension<AtomicColors>()!;
      expect(body.fontFamily, AtomicFonts.sans);
      expect(body.fontSize, AtomicType.bodyMedium.fontSize);
      expect(body.color, c.textPrimary);
    }
  });

  group('compatibility light theme bridge (ADR-011)', () {
    test('AppTheme.light carries AtomicColors.light explicitly', () {
      expect(AppTheme.light.extension<AtomicColors>(), same(AtomicColors.light));
    });

    test('AppTheme.light keeps the shipped look until pages migrate', () {
      expect(AppTheme.light.scaffoldBackgroundColor, AppColors.paper);
      expect(AppTheme.light.colorScheme.primary, AppColors.ink);
    });

    testWidgets('context.colors resolves the real extension under AppTheme.light',
        (tester) async {
      late AtomicColors seen;
      await pumpThemed(
        tester,
        Builder(builder: (context) {
          seen = context.colors;
          return const SizedBox();
        }),
        theme: AppTheme.light,
      );
      expect(seen, same(AtomicColors.light));
    });
  });

  for (final entry in atomicThemes.entries) {
    testWidgets('dialogs and sheets resolve the ${entry.key} palette', (tester) async {
      late AtomicColors seen;
      await pumpThemed(
        tester,
        Builder(builder: (context) {
          seen = context.colors;
          return const SizedBox();
        }),
        theme: entry.value,
      );
      expect(seen, same(entry.value.extension<AtomicColors>()));
      expect(entry.value.dialogTheme.backgroundColor, seen.surface);
      expect(entry.value.bottomSheetTheme.backgroundColor, seen.surface);
      expect(entry.value.filledButtonTheme.style?.backgroundColor?.resolve({}),
          seen.accent);
      expect(entry.value.filledButtonTheme.style?.foregroundColor?.resolve({}),
          seen.onAccent);
      expect(
          entry.value.outlinedButtonTheme.style?.foregroundColor?.resolve({}),
          seen.textPrimary);
      expect(
          entry.value.switchTheme.trackColor?.resolve({WidgetState.selected}),
          seen.accent);
      expect(entry.value.switchTheme.trackColor?.resolve({}), seen.badge);
      expect(entry.value.progressIndicatorTheme.color, seen.accent);
      expect(entry.value.textSelectionTheme.cursorColor, seen.accentText);
    });

    testWidgets(
        'AtomicDialog, AtomicSheet, and AtomicSnackBar resolve ${entry.key} tokens',
        (tester) async {
      final expected = entry.value.extension<AtomicColors>()!;
      late BuildContext rootContext;
      await pumpThemed(
        tester,
        Scaffold(
          body: Builder(builder: (context) {
            rootContext = context;
            return const SizedBox();
          }),
        ),
        theme: entry.value,
      );

      showAtomicDialog<bool>(
        context: rootContext,
        title: 'Delete draft?',
        body: 'This removes the local draft.',
        icon: AtomicIcons.trash,
        destructive: true,
        actions: const [
          AtomicDialogAction(label: 'Cancel', result: false),
          AtomicDialogAction(
            label: 'Delete',
            result: true,
            variant: AtomicButtonVariant.danger,
          ),
        ],
      );
      await tester.pumpAndSettle();
      final dialogMaterial = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(AtomicDialog<bool>),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(dialogMaterial.color, expected.surface);
      final barrier = tester.widget<ModalBarrier>(
        find.byType(ModalBarrier).last,
      );
      expect(barrier.color, expected.scrim);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      showAtomicSheet<void>(
        context: rootContext,
        builder: (_) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AtomicSheetAction(
              icon: AtomicIcons.trash,
              label: 'Empty',
              destructive: true,
              onTap: () => Navigator.of(rootContext).pop(),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
      expect(sheet.backgroundColor, expected.surface);
      expect(
        sheet.elevation,
        expected.brightness == Brightness.light ? 8 : 0,
      );
      final emptyText = tester.widget<Text>(find.text('Empty'));
      expect(emptyText.style?.color, expected.dangerText);
      await tester.tap(find.text('Empty'));
      await tester.pumpAndSettle();

      const AtomicSnackBar(
        text: 'Sync failed',
        millis: 1500,
        error: true,
      ).show(rootContext);
      await tester.pump();
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.backgroundColor, expected.inverseSurface);
      expect(
        snackBar.elevation,
        expected.brightness == Brightness.light ? 8 : 0,
      );
      final alertIcon = tester.widget<Icon>(find.byIcon(AtomicIcons.alertCircle));
      expect(alertIcon.color, AtomicSnackBar.errorColor(expected));
      final snackText = tester.widget<Text>(find.text('Sync failed'));
      expect(snackText.style?.color, expected.onInverse);
    });
  }
}
