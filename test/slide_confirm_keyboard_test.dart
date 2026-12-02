import 'dart:async';

import 'package:atomic_notes/utility/component/slide_confirm_dialog.dart';
import 'package:atomic_notes/utility/component/slide_to_confirm.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWidgets('drag-free confirmation supports ${key.keyLabel} once', (
      tester,
    ) async {
      var calls = 0;
      final pending = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SlideConfirmDialog(
              title: 'Empty the Recycle Bin',
              slideLabel: 'empty bin',
              consequences: const ['Frozen approved facts'],
              alternativeConfirmLabel: 'Delete approved notes permanently',
              onConfirmed: () async {
                calls++;
                await pending.future;
              },
            ),
          ),
        ),
      );
      final button = find.byKey(const ValueKey('drag-free-confirm'));
      await tester.ensureVisible(button);
      Focus.of(
        tester.element(find.text('Delete approved notes permanently')),
      ).requestFocus();
      await tester.pump();
      final competing = tester
          .widget<SlideToConfirm>(find.byType(SlideToConfirm))
          .onConfirmed;
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(calls, 1);
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
      await competing();
      await tester.sendKeyEvent(key);
      expect(calls, 1);
      pending.complete();
      await tester.pumpAndSettle();
      await competing();
      expect(calls, 1);
    });
  }
}
