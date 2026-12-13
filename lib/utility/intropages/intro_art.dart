import 'dart:math' as math;

import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/buttons/atomic_button.dart';
import 'package:atomic_notes/ui/motion/ambient.dart';
import 'package:atomic_notes/ui/motion/atomic_pressable.dart';
import 'package:atomic_notes/utility/intropages/hyper_intro_painters.dart';
import 'package:flutter/material.dart';

/// Shared hyper-frame animation clock owned by [IntroTour] so every visible
/// slide shares one [AmbientBudget] slot and halts cleanly on reduced motion.
class _IntroMotionScope extends InheritedNotifier<Animation<double>> {
  const _IntroMotionScope({
    required Animation<double> listenable,
    required super.child,
  }) : super(notifier: listenable);

  static Animation<double>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_IntroMotionScope>()?.notifier;
}

/// First-run onboarding vector scenes (`OnBoardingScreen`), rendered at native
/// display refresh rate using theme colour tokens.
enum IntroArtKind { grid, editor, sync, lock }

class IntroArt extends StatelessWidget {
  final IntroArtKind kind;
  const IntroArt(this.kind, {super.key});

  /// What each illustration shows, for screen readers.
  static String labelOf(IntroArtKind kind) => switch (kind) {
        IntroArtKind.grid => 'Illustration: a grid of note cards',
        IntroArtKind.editor => 'Illustration: a note with a checklist',
        IntroArtKind.sync => 'Illustration: a note syncing between two devices',
        IntroArtKind.lock => 'Illustration: a padlock over a stack of notes',
      };

  @override
  Widget build(BuildContext context) {
    final t = _IntroMotionScope.maybeOf(context)?.value ?? 0.0;
    final reduced = AtomicMotion.reduced(context);
    return Semantics(
      image: true,
      label: labelOf(kind),
      child: AspectRatio(
        aspectRatio: 1.15,
        child: CustomPaint(
          painter: AppIntroHyperPainter(
            sceneIndex: kind.index,
            t: t,
            reduced: reduced,
            colors: context.colors,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

/// Hyper-frame vector scenes for the Atomic Energy tour (`EnergyIntroScreen`),
/// replacing low-fps raster GIFs while preserving reduced-motion rest frames.
enum EnergyIntroArtKind { formation, peek, coin, costs }

class EnergyIntroArt extends StatelessWidget {
  const EnergyIntroArt(this.kind, {super.key, this.label});

  final EnergyIntroArtKind kind;
  final String? label;

  static String defaultLabelOf(EnergyIntroArtKind kind) => switch (kind) {
        EnergyIntroArtKind.formation => 'An atom forming',
        EnergyIntroArtKind.peek => 'The Atomic Energy mark',
        EnergyIntroArtKind.coin => 'An atom turning into a coin',
        EnergyIntroArtKind.costs => 'The Atomic Coin mark',
      };

  @override
  Widget build(BuildContext context) {
    final t = _IntroMotionScope.maybeOf(context)?.value ?? 0.0;
    final reduced = AtomicMotion.reduced(context);
    return Semantics(
      image: true,
      label: label ?? defaultLabelOf(kind),
      child: AspectRatio(
        aspectRatio: 1.15,
        child: CustomPaint(
          painter: EnergyIntroHyperPainter(
            sceneIndex: kind.index,
            t: t,
            reduced: reduced,
            colors: context.colors,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

/// One page of an intro tour.
class IntroTourPage {
  const IntroTourPage({
    required this.art,
    required this.eyebrow,
    required this.title,
    required this.body,
  });

  /// Built per frame so it can follow reduced motion. It should carry its
  /// own semantics label.
  final WidgetBuilder art;
  final String eyebrow;
  final String title;
  final String body;
}

/// The shared chrome of the onboarding tour and the Energy intro (screens
/// spec, Onboarding and Energy intro): "Skip" top right, then per page the
/// art in a large-radius frame filling about 45% of the height, the
/// headline in `display` and the body in `bodyLarge` `textSecondary`; at
/// the bottom the page-indicator pill on the left and a 64 dp accent round
/// "Next" button on the right, which becomes a [doneLabel] pill on the last
/// page.
///
/// Both Skip and the last-page action call [onFinish], once. Page changes slide
/// unless reduced motion is on, when they jump. One [AmbientLoop] drives both
/// the gentle float and hyper-frame vector motion while respecting the ambient
/// budget and reduced motion.
class IntroTour extends StatefulWidget {
  const IntroTour({
    super.key,
    required this.pages,
    required this.doneLabel,
    required this.onFinish,
  });

  final List<IntroTourPage> pages;
  final String doneLabel;
  final VoidCallback onFinish;

  @override
  State<IntroTour> createState() => _IntroTourState();
}

class _IntroTourState extends State<IntroTour>
    with SingleTickerProviderStateMixin, AmbientLoop<IntroTour> {
  final PageController _controller = PageController();
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 8),
  );
  int _page = 0;
  bool _finished = false;

  bool get _onLastPage => _page == widget.pages.length - 1;

  @override
  bool get wantsLoop => true;

  @override
  void startLoop() => _motion.repeat();

  @override
  void stopLoop() {
    _motion
      ..stop()
      ..value = 0;
  }

  /// Skip and the last-page action leave once, however fast they are tapped.
  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onFinish();
  }

  @override
  void dispose() {
    _motion.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    final target = (_page + 1).clamp(0, widget.pages.length - 1);
    if (AtomicMotion.reduced(context)) {
      _controller.jumpToPage(target);
    } else {
      _controller.animateToPage(target,
          duration: AtomicMotion.emphasized,
          curve: AtomicMotion.emphasizedCurve);
    }
  }

  Widget _dots(double page, int total) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          for (var i = 0; i < total; i++)
            _IntroDot(progress: (1 - (page - i).abs()).clamp(0, 1)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final total = widget.pages.length;
    return _IntroMotionScope(
      listenable: _motion,
      child: Scaffold(
        backgroundColor: c.canvas,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AtomicSpace.x5, AtomicSpace.x2, AtomicSpace.x3, 0),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: AtomicButton.text(
                    key: const ValueKey('intro-skip'),
                    label: 'Skip',
                    onPressed: _finish,
                  ),
                ),
              ),
              Expanded(
                child: PageView.builder(
                  controller: _controller,
                  itemCount: total,
                  onPageChanged: (v) => setState(() => _page = v),
                  itemBuilder: (context, i) => _IntroTourPageView(
                    page: widget.pages[i],
                    index: i,
                    total: total,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AtomicSpace.x5,
                    AtomicSpace.x3, AtomicSpace.x5, AtomicSpace.x6),
                child: Row(
                  children: [
                    Semantics(
                      key: const ValueKey('intro-indicator'),
                      label: 'Page ${_page + 1} of $total',
                      child: ExcludeSemantics(
                        child: AtomicMotion.reduced(context)
                            ? _dots(_page.toDouble(), total)
                            : AnimatedBuilder(
                                animation: _controller,
                                builder: (context, _) => _dots(
                                  _controller.hasClients
                                      ? _controller.page ?? _page.toDouble()
                                      : _page.toDouble(),
                                  total,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: AtomicSpace.x4),
                    const Spacer(),
                    if (_onLastPage)
                      Flexible(
                        flex: 4,
                        child: AtomicButton.primary(
                          key: const ValueKey('intro-done'),
                          label: widget.doneLabel,
                          size: AtomicButtonSize.large,
                          onPressed: _finish,
                        ),
                      )
                    else
                      _NextButton(onPressed: _next),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IntroDot extends StatelessWidget {
  const _IntroDot({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      width: AtomicSpace.x2 + AtomicSpace.x4 * progress,
      height: AtomicSpace.x2,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: AtomicRadius.pill,
          color: Color.lerp(colors.outlineStrong, colors.accent, progress),
        ),
      ),
    );
  }
}

/// The 64 dp accent round "Next" button with an arrow.
class _NextButton extends StatelessWidget {
  const _NextButton({required this.onPressed});
  final VoidCallback onPressed;

  static const double size = 64;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: 'Next',
      excludeFromSemantics: true,
      child: AtomicPressable(
        key: const ValueKey('intro-next'),
        onTap: onPressed,
        semanticsLabel: 'Next',
        excludeSemantics: true,
        minSize: size,
        child: SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
            child: Icon(AtomicIcons.arrowRight, size: 28, color: c.onAccent),
          ),
        ),
      ),
    );
  }
}

class _IntroTourPageView extends StatelessWidget {
  const _IntroTourPageView(
      {required this.page, required this.index, required this.total});
  final IntroTourPage page;
  final int index;
  final int total;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final motion = _IntroMotionScope.maybeOf(context);
    final t = motion?.value ?? 0.0;
    final reduced = AtomicMotion.reduced(context);
    final floatEnvelope =
        reduced ? 0.0 : (1.0 - math.cos(t * 2.0 * math.pi)) * 0.5;
    return LayoutBuilder(
      builder: (context, constraints) {
        final artHeight = math.max(120.0, constraints.maxHeight * 0.45);
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
              horizontal: AtomicSpace.x5, vertical: AtomicSpace.x3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: artHeight,
                child: DecoratedBox(
                  key: ValueKey('intro-art-frame-$index'),
                  decoration: BoxDecoration(
                    color: c.surfaceInset,
                    borderRadius: AtomicRadius.xLargeAll,
                  ),
                  child: ClipRRect(
                    borderRadius: AtomicRadius.xLargeAll,
                    child: Padding(
                      padding: const EdgeInsets.all(AtomicSpace.x4),
                      child: RepaintBoundary(
                        child: Transform.translate(
                          offset: Offset(0, -6 * floatEnvelope),
                          child: Center(child: page.art(context)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AtomicSpace.x6),
              Text(
                page.eyebrow,
                key: ValueKey('intro-eyebrow-$index'),
                style: AtomicType.labelLarge.copyWith(color: c.accentText),
              ),
              const SizedBox(height: AtomicSpace.x2),
              Semantics(
                header: true,
                child: Text(
                  page.title,
                  key: ValueKey('intro-title-$index'),
                  style: AtomicType.display.copyWith(color: c.textPrimary),
                ),
              ),
              const SizedBox(height: AtomicSpace.x3),
              Text(
                page.body,
                key: ValueKey('intro-body-$index'),
                style: AtomicType.bodyLarge.copyWith(color: c.textSecondary),
              ),
              const SizedBox(height: AtomicSpace.x4),
            ],
          ),
        );
      },
    );
  }
}
