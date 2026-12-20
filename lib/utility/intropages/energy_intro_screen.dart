import 'package:atomic_notes/database/energy_service.dart';
import 'package:atomic_notes/database/energy_store.dart';
import 'package:atomic_notes/utility/intropages/intro_art.dart';
import 'package:flutter/material.dart';
import 'package:hive_ce/hive_ce.dart';

/// One-time feature tour for Atomic Energy, Atomic Coins, and the long-press
/// sync popup. Shown once from the home screen (flagged in `authBox`), and
/// replayable from the Atomic Energy screen's "How it works" link.
///
/// Pushed on top of the home screen: it pops back when finished, rather than
/// replacing the route, so it works both as the auto-shown intro and as a
/// manual replay. Skip and "Got it" both set the flag; system Back leaves
/// it unset, so the tour shows again next time.
///
/// Grant details and sync prices follow the Server's limits. Capacity comes
/// from the signed-in wallet.
class EnergyIntroScreen extends StatefulWidget {
  const EnergyIntroScreen({super.key, this.store});

  final EnergyStore? store;

  /// authBox flag: has this device seen the energy tour yet.
  static const String seenFlag = 'hasSeenEnergyIntro';

  @override
  State<EnergyIntroScreen> createState() => _EnergyIntroScreenState();
}

class _EnergyIntroScreenState extends State<EnergyIntroScreen> {
  List<IntroTourPage> _pages(EnergyStore energy) {
    final limits = energy.limits;
    return [
      IntroTourPage(
        art: (_) => const EnergyIntroArt(
          EnergyIntroArtKind.formation,
          label: 'An atom forming',
        ),
        eyebrow: 'Atomic Energy',
        title: 'Energy powers\nyour sync.',
        body: '${limits.dailyGrantDescription(energy.wallet.energyCap)} '
            'Local note-taking is always '
            'free — energy only powers cloud sync.',
      ),
      IntroTourPage(
        art: (_) => const EnergyIntroArt(
          EnergyIntroArtKind.peek,
          label: 'The Atomic Energy mark',
        ),
        eyebrow: 'Quick peek',
        title: 'Long-press\nthe sync button.',
        body: 'Press and hold the sync button in the top bar to peek at your '
            'Atomic Energy and Coins without leaving your notes. Tap it as '
            'usual to sync.',
      ),
      IntroTourPage(
        art: (_) => const EnergyIntroArt(
          EnergyIntroArtKind.coin,
          label: 'An atom turning into a coin',
        ),
        eyebrow: 'Atomic Coins',
        title: 'Coins top up\nyour energy.',
        body: '1 Atomic Coin converts to ${limits.coinToEnergy} '
            'energy, and new accounts start with 5 coins. Convert whenever '
            'you like from the Atomic Energy screen.',
      ),
      IntroTourPage(
        art: (_) => const EnergyIntroArt(
          EnergyIntroArtKind.costs,
          label: 'The Atomic Coin mark',
        ),
        eyebrow: 'Sync costs',
        title: 'Instant or\nautomatic.',
        body: 'Charges apply per upload batch of up to 50 changed notes, '
            'limited by size. Each instant batch costs '
            '${limits.syncInstantCost} energy; each automatic batch costs '
            '${limits.syncStandardCost}, with one upload every '
            '${limits.standardInterval} across your account. Large instant syncs can cost more than '
            '${limits.syncInstantCost}. Receive-only sync is free. Changes '
            'waiting to upload stay on this device.',
      ),
    ];
  }

  Future<void> _finish() async {
    try {
      await Hive.box<bool>('authBox').put(EnergyIntroScreen.seenFlag, true);
    } catch (_) {
      // Non-fatal: worst case the tour shows again next launch.
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? EnergyService.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => IntroTour(
        doneLabel: 'Got it',
        onFinish: _finish,
        pages: _pages(store),
      ),
    );
  }
}
