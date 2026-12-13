import 'package:flutter/widgets.dart';
import 'package:flutter_svg/svg.dart';

/// Loads an icon from the bundled Atomic icon family
/// (`assets/Atomic Icons/...`), so Energy/Coin UI reuses the provided assets
/// instead of inventing a different visual style.
///
/// Available names: `atom`, `atomic-coin`, `electron`, `proton`, `neutron`,
/// `ad`. Note-capacity tiers: `tachyon`, `antimatter`, `monopole`,
/// `strangelet` (flat glyphs in `Icons-Without-label`; dimensional art for
/// these four also lives in `Icons-Without-label-2.5D`). Sets:
/// `Icons-Without-label` (default, clean glyphs), `Icons-With-label`,
/// `Icons-Without-label-2.5D` (dimensional, for heroes).
class AtomicIcon extends StatelessWidget {
  final String name;
  final double size;
  final String set;

  const AtomicIcon(
    this.name, {
    this.size = 24,
    this.set = 'Icons-Without-label',
    super.key,
  });

  /// Convenience: the Atomic Energy mark.
  const AtomicIcon.energy(
      {double size = 24, String set = 'Icons-Without-label', Key? key})
      : this('atom', size: size, set: set, key: key);

  /// Convenience: the Atomic Coin mark.
  const AtomicIcon.coin(
      {double size = 24, String set = 'Icons-Without-label', Key? key})
      : this('atomic-coin', size: size, set: set, key: key);

  static const Set<String> _transparent25dIcons = {
    'antimatter',
    'monopole',
    'strangelet',
    'tachyon',
  };

  bool get _isTransparent25d =>
      set == 'Icons-Without-label-2.5D' && _transparent25dIcons.contains(name);

  @override
  Widget build(BuildContext context) {
    final picture = SvgPicture.asset(
      'assets/Atomic Icons/$set/$name.svg',
      width: size,
      height: size,
      fit: BoxFit.contain,
    );
    if (_isTransparent25d) return picture;
    // The non-transparent SVG artboards include an opaque #F4F5F1 backdrop;
    // clip square plates to a circular badge instead of a sharp cream box.
    if (set == 'Icons-With-label') {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.16),
        child: picture,
      );
    }
    return ClipOval(child: picture);
  }
}
