import 'package:flutter/material.dart';
import '../../mascot/mascot_catalog.dart';
import '../../mascot/mascot_runtime.dart';
import '../../mascot/mascot_view.dart';

/// Runtime branding paths use the transparent theme-aware SVGs/PNGs for
/// in-app surfaces and the rounded tile previews for launcher selection UI.
abstract final class AtomicBrandAssets {
  static const lightLogo =
      'assets/new-atomic-icons/png/atomic-icon-on-light.png';
  static const darkLogo = 'assets/new-atomic-icons/png/atomic-icon-on-dark.png';
  static const lightTile = 'assets/new-atomic-icons/png/app-icon-light.png';
  static const darkTile = 'assets/new-atomic-icons/png/app-icon-dark.png';
}

int _decodeWidth(BuildContext context, double size) =>
    (size * MediaQuery.devicePixelRatioOf(context))
        .ceil()
        .clamp(1, 1024)
        .toInt();

class AtomicBrandMark extends StatelessWidget {
  const AtomicBrandMark({super.key, this.size = 44, this.onDark});

  final double size;
  final bool? onDark;

  @override
  Widget build(BuildContext context) {
    final dark = onDark ?? (Theme.of(context).brightness == Brightness.dark);
    return Image.asset(
      dark ? AtomicBrandAssets.darkLogo : AtomicBrandAssets.lightLogo,
      width: size,
      height: size,
      cacheWidth: _decodeWidth(context, size),
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
    );
  }
}

/// Displays only the supplied catalog artwork. Small accents remain still.
class DevBehindYouMascot extends StatelessWidget {
  const DevBehindYouMascot({
    super.key,
    this.size = 72,
    this.secondary = false,
    this.interactive = false,
    this.clipRest = Duration.zero,
    this.onAdvance,
    this.semanticActionLabel = 'change animation',
  });
  final double size;
  final bool secondary;
  final bool interactive;
  final Duration clipRest;
  final VoidCallback? onAdvance;
  final String semanticActionLabel;

  @override
  Widget build(BuildContext context) {
    final scope = MascotScope.maybeOf(context);
    Widget artwork() {
      final preferences = scope?.preferences.state.desired;
      final desired = MascotCatalog.findById(preferences?.selectedId ?? '');
      final mascot = desired ?? MascotCatalog.defaultMascot;
      final view = MascotView(
        mascot: mascot,
        resolver: scope?.resolver ?? BundledMascotResolver.instance,
        size: size,
        interactive: interactive,
        clipRest: clipRest,
        onAdvance: onAdvance,
        semanticActionLabel: semanticActionLabel,
        animationsEnabled: !secondary &&
            size >= 64 &&
            (preferences?.animationsEnabled ?? true),
        routeVisible: ModalRoute.of(context)?.isCurrent ?? true,
      );
      return SizedBox(
        width: size,
        height: size,
        child: ClipOval(
          child: interactive
              ? OverflowBox(
                  maxWidth: size + 4,
                  maxHeight: size + 4,
                  child: view,
                )
              : view,
        ),
      );
    }

    if (scope == null) return artwork();
    return StreamBuilder(
      stream: scope.preferences.stream,
      builder: (context, _) => artwork(),
    );
  }
}
