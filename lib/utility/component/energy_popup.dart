import 'package:atomic_notes/database/energy_service.dart';
import 'package:atomic_notes/state/energy/energy_cubit.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/buttons/atomic_button.dart';
import 'package:atomic_notes/ui/cards/atomic_card.dart';
import 'package:atomic_notes/ui/feedback/progress.dart';
import 'package:atomic_notes/utility/component/atomic_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Compact Atomic Energy / Coins popup shown on a long-press of the Sync
/// button (screens spec, Energy popup): a centred card that scales in,
/// showing energy and coins, with "Open energy" and "Dismiss". A tap outside
/// or Back dismisses it too; it scrolls instead of overflowing.
Future<void> showEnergyPopup(BuildContext context) {
  final c = context.colors;
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss',
    barrierColor: c.scrim,
    transitionDuration:
        AtomicMotion.fade(context, const Duration(milliseconds: 200)),
    pageBuilder: (ctx, a1, a2) => const _EnergyPopup(),
    transitionBuilder: (_, animation, __, child) =>
        _EnergyPopupTransition(animation: animation, child: child),
  );
}

class _EnergyPopupTransition extends StatefulWidget {
  const _EnergyPopupTransition({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_EnergyPopupTransition> createState() => _EnergyPopupTransitionState();
}

class _EnergyPopupTransitionState extends State<_EnergyPopupTransition> {
  late final CurvedAnimation _fade = CurvedAnimation(
    parent: widget.animation,
    curve: AtomicMotion.standardCurve,
    reverseCurve: AtomicMotion.exitCurve,
  );
  late final Animation<double> _scale =
      Tween<double>(begin: 0.92, end: 1).animate(_fade);
  bool _skipScale = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Once interrupted, keep this popup at rest even if motion is reenabled
    // before its existing fade ends.
    if (AtomicMotion.reduced(context)) _skipScale = true;
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _fade,
        child: ScaleTransition(
          scale: _skipScale ? const AlwaysStoppedAnimation(1) : _scale,
          child: widget.child,
        ),
      );
}

class _EnergyPopup extends StatelessWidget {
  const _EnergyPopup();

  @override
  Widget build(BuildContext context) {
    return BlocProvider<EnergyCubit>(
      // Freshen quietly when opened; the popup renders cached values immediately.
      create: (_) => EnergyCubit(store: EnergyService.instance)..refresh(),
      child: const _EnergyPopupView(),
    );
  }
}

class _EnergyPopupView extends StatelessWidget {
  const _EnergyPopupView();

  static const double maxWidth = 360;

  void _openPage(BuildContext context) {
    Navigator.of(context).pop(); // close popup first
    Navigator.of(context).pushNamed('/energypage');
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(AtomicSpace.x6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: maxWidth),
            child: Material(
              key: const ValueKey('energy-popup'),
              type: MaterialType.transparency,
              child: AtomicCard(
                padding: EdgeInsets.zero,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AtomicSpace.x4),
                  child: BlocBuilder<EnergyCubit, EnergyState>(
                    builder: (context, energy) => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Balances(energy: energy),
                        const SizedBox(height: AtomicSpace.x2),
                        ExcludeSemantics(
                          child:
                              ProgressBar(value: energy.wallet.energyFraction),
                        ),
                        const SizedBox(height: AtomicSpace.x4),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: AtomicSpace.x2,
                          runSpacing: AtomicSpace.x2,
                          children: [
                            AtomicButton.text(
                              key: const ValueKey('energy-popup-dismiss'),
                              size: AtomicButtonSize.compact,
                              label: 'Dismiss',
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                            AtomicButton.primary(
                              key: const ValueKey('energy-popup-open'),
                              size: AtomicButtonSize.compact,
                              label: 'Open energy',
                              onPressed: () => _openPage(context),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Balances extends StatelessWidget {
  const _Balances({required this.energy});

  final EnergyState energy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth < 288;
      final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
      final stacked = constraints.maxWidth < 232 * scale ||
          scale > 1.2 ||
          energy.coins.toString().length > 6 ||
          energy.energyCap.toString().length > 3;
      final small = compact && !stacked;
      final iconSize = small ? 20.0 : 26.0;

      Widget balance(Widget icon, String label, String value) {
        return Row(
          children: [
            ExcludeSemantics(child: icon),
            SizedBox(width: small ? AtomicSpace.x1 : AtomicSpace.x2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: AtomicType.bodySmall
                          .copyWith(color: c.textSecondary)),
                  Text(value,
                      style: AtomicType.numeric(small
                              ? AtomicType.titleMedium
                              : AtomicType.titleLarge)
                          .copyWith(color: c.textPrimary)),
                ],
              ),
            ),
          ],
        );
      }

      final power = Semantics(
        container: true,
        label: 'Atomic energy, ${energy.energy} of ${energy.energyCap}',
        excludeSemantics: true,
        child: balance(AtomicIcon.energy(size: iconSize), 'Atomic energy',
            '${energy.energy} / ${energy.energyCap}'),
      );
      final coins = MergeSemantics(
        child: balance(
            AtomicIcon.coin(size: iconSize), 'Atomic coins', '${energy.coins}'),
      );

      if (stacked) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [power, const SizedBox(height: AtomicSpace.x3), coins],
        );
      }
      return Row(
        children: [
          Expanded(flex: small ? 6 : 7, child: power),
          SizedBox(
            height: 40,
            child: VerticalDivider(
              thickness: 1,
              width: small ? AtomicSpace.x3 : AtomicSpace.x5,
              color: c.outline,
            ),
          ),
          Expanded(flex: 5, child: coins),
        ],
      );
    });
  }
}
