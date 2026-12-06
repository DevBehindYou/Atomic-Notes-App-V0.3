import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/ui/cards/atomic_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

/// Loading placeholder. Mirrors the real note card's structure — card surface,
/// metadata bar, divider, title bar, body lines — so nothing shifts when the
/// data arrives.
class NoteSkeleton extends StatelessWidget {
  const NoteSkeleton({super.key});

  // Kept in sync with home_page.dart's _responsiveColumnCount so the
  // loading skeleton doesn't visibly reflow into a different column
  // count once real data loads.
  int _responsiveColumnCount(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 1100) return 5;
    if (width >= 800) return 4;
    if (width >= 550) return 3;
    return 2;
  }

  Widget _bar({
    required Color color,
    required double widthFactor,
    double height = 10,
  }) {
    return FractionallySizedBox(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: widthFactor,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: AtomicRadius.smallAll,
        ),
        child: SizedBox(height: height),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final margin = AtomicSpace.screenMargin(MediaQuery.sizeOf(context).width);
    return ExcludeSemantics(
      child: MasonryGridView.count(
        padding: EdgeInsets.fromLTRB(
            margin, AtomicSpace.x2, margin, AtomicSpace.fabClearance),
        crossAxisCount: _responsiveColumnCount(context),
        mainAxisSpacing: AtomicSpace.gridGap,
        crossAxisSpacing: AtomicSpace.gridGap,
        itemCount: 6,
        itemBuilder: (context, index) {
          // Vary the body length a little so the grid looks like real content.
          final int lines = 2 + (index % 3);
          return AtomicCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _bar(color: c.surfaceInset, widthFactor: 0.55, height: 8),
                const SizedBox(height: AtomicSpace.x2),
                SizedBox(
                  width: double.infinity,
                  height: 1,
                  child: ColoredBox(color: c.outline),
                ),
                const SizedBox(height: AtomicSpace.x2),
                _bar(color: c.surfaceInset, widthFactor: 0.85, height: 14),
                const SizedBox(height: AtomicSpace.x2),
                for (int i = 0; i < lines; i++) ...[
                  _bar(
                    color: c.surfaceInset,
                    widthFactor: i == lines - 1 ? 0.5 : 0.95,
                    height: 8,
                  ),
                  const SizedBox(height: 6),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
