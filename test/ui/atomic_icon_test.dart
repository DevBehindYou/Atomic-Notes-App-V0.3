import 'package:atomic_notes/utility/component/atomic_icon.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/themed.dart';

void main() {
  for (final MapEntry(key: name, value: theme) in atomicThemes.entries) {
    group('AtomicIcon clipping ($name)', () {
      testWidgets('clips cream-backed atom and coin badges to circles',
          (tester) async {
        await pumpThemed(
          tester,
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AtomicIcon('atom', size: 40, set: 'Icons-Without-label-2.5D'),
              AtomicIcon.coin(size: 40, set: 'Icons-Without-label-2.5D'),
              AtomicIcon.energy(size: 32),
              AtomicIcon.coin(size: 32),
            ],
          ),
          theme: theme,
        );
        expect(find.byType(AtomicIcon), findsNWidgets(4));
        expect(find.byType(ClipOval), findsNWidgets(4));
        expect(find.byType(SvgPicture), findsNWidgets(4));
      });

      testWidgets('leaves already-transparent 2.5D tier icons unclipped',
          (tester) async {
        await pumpThemed(
          tester,
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AtomicIcon('tachyon', size: 32, set: 'Icons-Without-label-2.5D'),
              AtomicIcon('antimatter',
                  size: 32, set: 'Icons-Without-label-2.5D'),
              AtomicIcon('monopole', size: 32, set: 'Icons-Without-label-2.5D'),
              AtomicIcon('strangelet',
                  size: 32, set: 'Icons-Without-label-2.5D'),
            ],
          ),
          theme: theme,
        );
        expect(find.byType(AtomicIcon), findsNWidgets(4));
        expect(find.byType(ClipOval), findsNothing);
        expect(find.byType(SvgPicture), findsNWidgets(4));
      });
    });
  }
}
