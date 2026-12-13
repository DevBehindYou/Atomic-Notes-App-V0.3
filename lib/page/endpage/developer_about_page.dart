import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/headers/page_header.dart';
import 'package:atomic_notes/ui/motion/atomic_haptics.dart';
import 'package:atomic_notes/ui/motion/atomic_pressable.dart';
import 'package:atomic_notes/ui/motion/entrance.dart';
import 'package:atomic_notes/ui/overlays/atomic_snack_bar.dart';
import 'package:atomic_notes/ui/rows/settings_row.dart';
import 'package:atomic_notes/utility/web_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Dedicated Developer About screen (`/developer`), linked from Settings -> About.
///
/// Shows the DevBehindYou worker mascot (with static reduced-motion fallback),
/// maker story, and external GitHub and website links.
class DeveloperAboutPage extends StatefulWidget {
  const DeveloperAboutPage({super.key, this.openUrl});

  static const String title = 'Developer';
  static const String developerName = 'DevBehindYou';
  static const String animatedWorkerAsset =
      'assets/Atomic Icons/devbehindyou-worker.gif';
  static const String staticWorkerAsset =
      'assets/new-atomic-icons/png/devbehindyou-worker-static.png';

  /// Opens an external link; defaults to [WebLinks.open]. Injectable for tests.
  final Future<bool> Function(String url)? openUrl;

  @override
  State<DeveloperAboutPage> createState() => _DeveloperAboutPageState();
}

const String _storyHeadline = 'Built by one developer, after one bad evening.';

const String _storyBody =
    'I kept everything in a notes app: tasks, expenses, prescriptions, work links. '
    'One evening a stranger took over my X account, and my Gmail turned up on sites I never joined. '
    'I had no idea where my notes lived or who could reach them. '
    'So I built Atomic Notes to answer both.';

const String _principle =
    'Nothing to hide still leaves plenty to protect. Write freely. Keep the key.';

const String _githubSvg =
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" '
    'stroke-linecap="round" stroke-linejoin="round">'
    '<path d="M9 19c-4.3 1.4 -4.3 -2.5 -6 -3m12 5v-3.5c0 -1 .1 -1.4 -.5 -2'
    'c2.8 -.3 5.5 -1.4 5.5 -6a4.6 4.6 0 0 0 -1.3 -3.2a4.2 4.2 0 0 0 -.1 -3.2'
    's-1.1 -.3 -3.5 1.3a12.3 12.3 0 0 0 -6.2 0c-2.4 -1.6 -3.5 -1.3 -3.5 -1.3'
    'a4.2 4.2 0 0 0 -.1 3.2a4.6 4.6 0 0 0 -1.3 3.2c0 4.6 2.7 5.7 5.5 6'
    'c-.6 .6 -.6 1.2 -.5 2v3.5"/>'
    '</svg>';

const String _globeSvg =
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" '
    'stroke-linecap="round" stroke-linejoin="round">'
    '<circle cx="12" cy="12" r="9"/>'
    '<path d="M3.6 9h16.8"/><path d="M3.6 15h16.8"/>'
    '<path d="M11.5 3a17 17 0 0 0 0 18"/><path d="M12.5 3a17 17 0 0 1 0 18"/>'
    '</svg>';

class _DeveloperAboutPageState extends State<DeveloperAboutPage> {
  final ScrollController _scroll = ScrollController();

  /// The collapsed header title appears once the large title scrolls away.
  final ValueNotifier<bool> _titleAway = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _titleAway.value =
        _scroll.hasClients && _scroll.offset > AtomicSpace.x10);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _titleAway.dispose();
    super.dispose();
  }

  Future<void> _openExternal(String url) async {
    final opened = await (widget.openUrl ?? WebLinks.open)(url);
    if (!mounted || opened) return;
    AtomicSnackBar(
      text: "Couldn't open the browser. Visit $url",
      millis: 3500,
      error: true,
    ).show(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final margin = AtomicSpace.screenMargin(MediaQuery.sizeOf(context).width);
    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        bottom: false,
        child: EntranceGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: _titleAway,
                builder: (context, away, _) => AtomicPageHeader(
                  title: DeveloperAboutPage.title,
                  showTitle: away,
                ),
              ),
              Expanded(
                child: ListView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(margin, 0, margin,
                      AtomicSpace.x8 + MediaQuery.paddingOf(context).bottom),
                  children: [
                    const Entrance(
                      index: 0,
                      child: PageTitle(DeveloperAboutPage.title),
                    ),
                    const SizedBox(height: AtomicSpace.x4),
                    const Entrance(index: 1, child: _DeveloperMasthead()),
                    const SizedBox(height: AtomicSpace.sectionGap),
                    const Entrance(index: 2, child: _AboutMeCard()),
                    const SizedBox(height: AtomicSpace.sectionGap),
                    Entrance(
                      index: 3,
                      child: SettingsGroup(
                        label: 'Links',
                        children: [
                          _ExternalLinkRow(
                            key: const ValueKey('developer-github'),
                            svg: _githubSvg,
                            title: 'GitHub',
                            caption: 'github.com/DevBehindYou',
                            onTap: () => _openExternal(WebLinks.github),
                          ),
                          _ExternalLinkRow(
                            key: const ValueKey('developer-website'),
                            svg: _globeSvg,
                            title: 'Website',
                            caption: 'atomic-notes.devbehindyou.com',
                            onTap: () =>
                                _openExternal(WebLinks.developerWebsite),
                          ),
                        ],
                      ),
                    ),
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

class _DeveloperMasthead extends StatelessWidget {
  const _DeveloperMasthead();

  static const double _avatarSize = 112;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reduced = AtomicMotion.reduced(context);
    final asset = reduced
        ? DeveloperAboutPage.staticWorkerAsset
        : DeveloperAboutPage.animatedWorkerAsset;
    final decodeWidth = (_avatarSize * MediaQuery.devicePixelRatioOf(context))
        .ceil()
        .clamp(1, 512);

    return Column(
      key: const ValueKey('developer-masthead'),
      children: [
        Semantics(
          container: true,
          image: true,
          label: 'DevBehindYou worker mascot',
          excludeSemantics: true,
          child: Container(
            width: _avatarSize,
            height: _avatarSize,
            decoration: BoxDecoration(
              color: c.surface,
              shape: BoxShape.circle,
              border: Border.all(color: c.outline, width: 1.5),
            ),
            child: ClipOval(
              child: Image.asset(
                asset,
                width: _avatarSize,
                height: _avatarSize,
                cacheWidth: decodeWidth,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
                errorBuilder: (_, __, ___) => Center(
                  child: Icon(
                    AtomicIcons.userCircle,
                    size: 56,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: AtomicSpace.x4),
        Semantics(
          header: true,
          child: Text(
            DeveloperAboutPage.developerName,
            textAlign: TextAlign.center,
            style: AtomicType.headlineMedium.copyWith(color: c.textPrimary),
          ),
        ),
        const SizedBox(height: AtomicSpace.x1),
        Text(
          'Independent Developer · Atomic Notes',
          textAlign: TextAlign.center,
          style: AtomicType.bodyMedium.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}

class _AboutMeCard extends StatelessWidget {
  const _AboutMeCard();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsGroup(
      label: 'About me',
      children: [
        Padding(
          padding: const EdgeInsets.all(AtomicSpace.x4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  _storyHeadline,
                  style: AtomicType.titleMedium.copyWith(color: c.textPrimary),
                ),
              ),
              const SizedBox(height: AtomicSpace.x2),
              Text(
                _storyBody,
                style: AtomicType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              const SizedBox(height: AtomicSpace.x4),
              Container(
                padding: const EdgeInsets.all(AtomicSpace.x3),
                decoration: BoxDecoration(
                  color: c.surfaceInset,
                  borderRadius: AtomicRadius.mediumAll,
                ),
                child: Text(
                  _principle,
                  style: AtomicType.bodyMedium.copyWith(color: c.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ExternalLinkRow extends StatelessWidget {
  const _ExternalLinkRow({
    super.key,
    required this.svg,
    required this.title,
    required this.caption,
    required this.onTap,
  });

  final String svg;
  final String title;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AtomicPressable(
      button: true,
      semanticsLabel: '$title. $caption',
      excludeSemantics: true,
      borderRadius: BorderRadius.zero,
      haptic: AtomicHaptic.selection,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: SettingsRow.minHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AtomicSpace.x4,
            vertical: AtomicSpace.x3,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.surfaceInset,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: SvgPicture.string(
                    svg,
                    width: 20,
                    height: 20,
                    colorFilter: ColorFilter.mode(
                      c.textPrimary,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AtomicSpace.x3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style:
                          AtomicType.titleMedium.copyWith(color: c.textPrimary),
                    ),
                    Text(
                      caption,
                      style:
                          AtomicType.bodySmall.copyWith(color: c.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AtomicSpace.x2),
              Icon(
                AtomicIcons.externalLink,
                size: 20,
                color: c.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
