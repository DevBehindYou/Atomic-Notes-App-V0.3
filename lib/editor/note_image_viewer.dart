import 'dart:math' as math;
import 'dart:typed_data';

import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:flutter/material.dart';

/// A read-only view of the editor's existing bytes. It never touches the note,
/// image picker, compressor or persistence path.
///
/// Matches the revamped black modal viewer style in both themes (44 dp
/// translucent round controls in 48 dp targets, `Fit` / scale readout pill,
/// double-tap toggle, image-proportional sizing within safe screen bounds, and
/// optional image index / remove action).
class NoteImageViewer extends StatefulWidget {
  const NoteImageViewer({
    required this.bytes,
    this.imageIndex,
    this.imageCount,
    this.onRemove,
    super.key,
  });

  final Uint8List bytes;

  /// 1-based position within the note's images, shown when [imageCount] > 1.
  final int? imageIndex;
  final int? imageCount;

  /// Optional callback to request removing this image (the viewer closes before
  /// invoking it so the editor owns its confirmation dialog).
  final VoidCallback? onRemove;

  @override
  State<NoteImageViewer> createState() => _NoteImageViewerState();
}

class _NoteImageViewerState extends State<NoteImageViewer> {
  final _transform = TransformationController();
  late MemoryImage _provider;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Size? _imageSize;
  Size? _viewport;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _provider = MemoryImage(widget.bytes);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_imageSize == null && !_failed && _stream == null) _resolveImage();
  }

  @override
  void didUpdateWidget(NoteImageViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) {
      _detachListener();
      _release();
      _provider = MemoryImage(widget.bytes);
      _imageSize = null;
      _failed = false;
      _resetZoom();
      _resolveImage();
    }
  }

  void _resolveImage() {
    // Resolve through Flutter's asynchronous decoder and shared image cache.
    // Decoder dimensions also account for orientation metadata. This listener
    // retains dimensions only; each delivered ImageInfo must be disposed.
    _stream = _provider.resolve(createLocalImageConfiguration(context));
    _listener = ImageStreamListener((info, _) {
      final size =
          Size(info.image.width.toDouble(), info.image.height.toDouble());
      info.dispose();
      _detachListener();
      if (mounted) setState(() => _imageSize = size);
    }, onError: (Object error, StackTrace? stack) {
      _detachListener();
      if (mounted) setState(() => _failed = true);
    });
    _stream!.addListener(_listener!);
  }

  void _detachListener() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
  }

  /// The viewer's full-size decode is its own: drop it from the cache once
  /// nothing shows it, so it is not kept after the popup closes.
  void _release() =>
      PaintingBinding.instance.imageCache.evict(_provider, includeLive: false);

  @override
  void dispose() {
    _detachListener();
    _release();
    _transform.dispose();
    super.dispose();
  }

  void _resetZoom() => _transform.value = Matrix4.identity();

  void _zoom(double factor) {
    final viewport = _viewport;
    if (viewport == null) return;
    final current = _transform.value;
    final oldScale = current.getMaxScaleOnAxis();
    final scale = (oldScale * factor).clamp(1.0, 5.0);
    final ratio = scale / oldScale;
    final translation = current.getTranslation();
    // Keep the same image point under the centre when using buttons. Clamp
    // panning back inside the image when zooming out after dragging.
    final x = (viewport.width / 2 * (1 - ratio) + translation.x * ratio)
        .clamp(viewport.width * (1 - scale), 0.0);
    final y = (viewport.height / 2 * (1 - ratio) + translation.y * ratio)
        .clamp(viewport.height * (1 - scale), 0.0);
    _transform.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(x, y, 0);
  }

  void _toggleDoubleTapZoom() {
    final scale = _transform.value.getMaxScaleOnAxis();
    if (scale > 1.01) {
      _resetZoom();
    } else {
      _zoom(2.0);
    }
  }

  /// The viewer's own colours: black in both themes.
  static const Color _backdrop = AtomicPalette.black;
  static const Color _content = AtomicPalette.gray50;
  static const Color _muted = AtomicPalette.gray500;
  static const Color _disabled = AtomicPalette.gray450;
  static final Color _translucent =
      AtomicPalette.gray50.withValues(alpha: 0.14);

  static const String _hintText =
      'Pinch or use the buttons to zoom, up to 5×. Double-tap to fit.';

  String _zoomLabel(double scale) {
    if (scale <= 1.01) return 'Fit';
    final rounded = (scale * 10).round() / 10;
    return '${rounded == rounded.roundToDouble() ? rounded.toInt() : rounded}×';
  }

  String _headerTitle(String zoomText) {
    final idx = widget.imageIndex;
    final count = widget.imageCount;
    if (idx != null && count != null && count > 1) {
      return 'Image $idx of $count · $zoomText';
    }
    return 'Image · $zoomText';
  }

  /// A 44 dp round control centred in a 48 dp target.
  Widget _control(
    String label,
    IconData icon,
    VoidCallback? action, {
    Color? foreground,
    Color? background,
  }) =>
      MergeSemantics(
        child: Tooltip(
          message: label,
          child: SizedBox.square(
            dimension: AtomicSpace.minTarget,
            child: Center(
              child: IconButton(
                onPressed: action,
                style: IconButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  fixedSize: const Size(44, 44),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.padded,
                  foregroundColor: foreground ?? _content,
                  backgroundColor: background ?? _translucent,
                  disabledForegroundColor: _disabled,
                  disabledBackgroundColor: Colors.transparent,
                  shape: const CircleBorder(),
                ),
                icon: Icon(icon, size: 22),
              ),
            ),
          ),
        ),
      );

  Widget _resetPill(String zoomText, bool enabled) {
    const label = 'Reset zoom';
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: label,
      value: zoomText,
      onTap: enabled ? _resetZoom : null,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: AtomicSpace.minTarget,
            minHeight: AtomicSpace.minTarget,
          ),
          child: Center(
            child: FilledButton(
              onPressed: enabled ? _resetZoom : null,
              style: FilledButton.styleFrom(
                minimumSize: const Size(56, 44),
                padding: const EdgeInsets.symmetric(horizontal: AtomicSpace.x4),
                backgroundColor: _content,
                foregroundColor: _backdrop,
                disabledBackgroundColor: _translucent,
                disabledForegroundColor: _disabled,
                shape: const StadiumBorder(),
                tapTargetSize: MaterialTapTargetSize.padded,
                elevation: 0,
              ),
              child: Text(
                zoomText,
                maxLines: 1,
                softWrap: false,
                textScaler:
                    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
                style: AtomicType.labelLarge.copyWith(
                  color: enabled ? _backdrop : _disabled,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    // Dialog adds viewInsets automatically; add viewPadding edges not already
    // covered by the active keyboard so the viewer stays clear of status and
    // navigation bars on all sides.
    final safeBottom = math.max(0.0, viewPadding.bottom - viewInsets.bottom);
    final insetPadding = EdgeInsets.fromLTRB(
      math.max(AtomicSpace.x4, viewPadding.left + AtomicSpace.x2),
      math.max(AtomicSpace.x4, viewPadding.top + AtomicSpace.x2),
      math.max(AtomicSpace.x4, viewPadding.right + AtomicSpace.x2),
      math.max(AtomicSpace.x4, safeBottom + AtomicSpace.x2),
    );
    return Dialog(
      backgroundColor: _backdrop,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding,
      constraints: const BoxConstraints(minWidth: 0),
      shape: const RoundedRectangleBorder(
        borderRadius: AtomicRadius.largeAll,
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(builder: (context, bounds) {
        final pillScaler =
            MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
        final pillPainter = TextPainter(
          text: const TextSpan(
            text: '2.5×',
            style: AtomicType.labelLarge,
          ),
          textDirection: Directionality.of(context),
          textScaler: pillScaler,
          maxLines: 1,
        )..layout();
        // Pill: horizontal padding (16 * 2) + label + safety headroom, min 56;
        // Capsule: 2 buttons (48 * 2) + 2 gaps (4 * 2) + capsule pad (6 * 2) + dialog pad (16 * 2).
        final pillMinWidth =
            math.max(56.0, pillPainter.width + AtomicSpace.x4 * 2 + 4.0);
        pillPainter.dispose();
        final capsuleMinWidth = AtomicSpace.minTarget * 2 +
            AtomicSpace.x1 * 2 +
            12.0 +
            pillMinWidth;
        final minDialogWidth =
            math.max(248.0, capsuleMinWidth + AtomicSpace.x4 * 2);
        final minContentWidth = math.min(bounds.maxWidth, minDialogWidth);
        final showHint = bounds.maxHeight >= 460 &&
            MediaQuery.textScalerOf(context).scale(1) <= 1.6;
        var hintHeight = 0.0;
        if (showHint) {
          final hintPainter = TextPainter(
            text: TextSpan(
              text: _hintText,
              style: AtomicType.bodySmall.copyWith(color: _muted),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 2,
          )..layout(
              maxWidth: math.max(1.0, minContentWidth - AtomicSpace.x4 * 2),
            );
          hintHeight = hintPainter.height + AtomicSpace.x2;
          hintPainter.dispose();
        }
        // Bottom zoom capsule is 60 dp tall (48 target + 6x2 capsule padding),
        // top header is 48 dp, plus vertical gaps and outer padding.
        final chromeHeight =
            48.0 + 60.0 + hintHeight + AtomicSpace.x2 * 2 + AtomicSpace.x4 * 2;
        final maxWidth = math.max(1.0, bounds.maxWidth - AtomicSpace.x4 * 2);
        final maxHeight = math.max(48.0, bounds.maxHeight - chromeHeight);
        final size = _imageSize;
        final fitted = size == null
            ? Size(math.min(maxWidth, 240), math.min(maxHeight, 120))
            : applyBoxFit(BoxFit.contain, size, Size(maxWidth, maxHeight))
                .destination;
        if (_viewport != fitted) {
          final previous = _viewport;
          _viewport = fitted;
          if (previous != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _resetZoom();
            });
          }
        }
        final contentWidth = math.min(
          bounds.maxWidth,
          math.max(fitted.width + AtomicSpace.x4 * 2, minContentWidth),
        );

        Widget buildViewport() {
          if (_failed) {
            return Center(
              heightFactor: 1,
              child: Semantics(
                liveRegion: true,
                child: Text(
                  'Image could not be displayed.',
                  textAlign: TextAlign.center,
                  style: AtomicType.bodyMedium.copyWith(color: _content),
                ),
              ),
            );
          }
          if (size == null) {
            return SizedBox(
              width: fitted.width,
              height: fitted.height,
              child: const Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Loading image',
                  color: AtomicPalette.orange500,
                ),
              ),
            );
          }
          return SizedBox.fromSize(
            size: fitted,
            child: GestureDetector(
              onDoubleTap: _toggleDoubleTapZoom,
              child: ClipRRect(
                borderRadius: AtomicRadius.smallAll,
                child: InteractiveViewer(
                  transformationController: _transform,
                  minScale: 1,
                  maxScale: 5,
                  child: Image(
                    image: _provider,
                    width: fitted.width,
                    height: fitted.height,
                    fit: BoxFit.contain,
                    semanticLabel: 'Full size note image',
                    errorBuilder: (_, __, ___) => Center(
                      heightFactor: 1,
                      child: Text(
                        'Image could not be displayed.',
                        textAlign: TextAlign.center,
                        style: AtomicType.bodyMedium.copyWith(color: _content),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final column = Padding(
          padding: const EdgeInsets.all(AtomicSpace.x4),
          child: ValueListenableBuilder<Matrix4>(
            valueListenable: _transform,
            builder: (context, transform, _) {
              final scale = transform.getMaxScaleOnAxis();
              final zoomText = _zoomLabel(scale);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      _control(
                        'Close image',
                        AtomicIcons.x,
                        () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Semantics(
                          namesRoute: true,
                          header: true,
                          child: Text(
                            _headerTitle(zoomText),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AtomicType.bodySmall.copyWith(
                              color: _muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (widget.onRemove != null)
                        _control(
                          'Remove image',
                          AtomicIcons.trash,
                          () {
                            Navigator.of(context).pop();
                            widget.onRemove!();
                          },
                          foreground: AtomicPalette.red400,
                        )
                      else
                        const SizedBox.square(dimension: AtomicSpace.minTarget),
                    ],
                  ),
                  const SizedBox(height: AtomicSpace.x2),
                  buildViewport(),
                  if (showHint) ...[
                    const SizedBox(height: AtomicSpace.x2),
                    Text(
                      _hintText,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AtomicType.bodySmall.copyWith(color: _muted),
                    ),
                  ],
                  const SizedBox(height: AtomicSpace.x2),
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: _translucent,
                      borderRadius: AtomicRadius.pill,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _control(
                          'Zoom out',
                          Icons.remove,
                          size != null && scale > 1.01
                              ? () => _zoom(1 / 1.5)
                              : null,
                          background: Colors.transparent,
                        ),
                        const SizedBox(width: AtomicSpace.x1),
                        _resetPill(zoomText, size != null),
                        const SizedBox(width: AtomicSpace.x1),
                        _control(
                          'Zoom in',
                          AtomicIcons.plus,
                          size != null && scale < 5 ? () => _zoom(1.5) : null,
                          background: Colors.transparent,
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        );

        return SingleChildScrollView(
          child: SizedBox(width: contentWidth, child: column),
        );
      }),
    );
  }
}
