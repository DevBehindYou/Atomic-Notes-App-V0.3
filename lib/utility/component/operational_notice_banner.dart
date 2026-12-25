import 'package:atomic_notes/api/operational_notices.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/buttons/atomic_icon_button.dart';
import 'package:flutter/material.dart';

/// Compact, purely informational in-app banner for a public CT48 operational
/// notice. Uses existing Atomic theme tokens, pairs every severity/phase with
/// an icon and explicit text label, wraps safely at 320 dp / 2.0x text scale,
/// and never blocks navigation, editing, saves, sync, sign-out, or recovery.
class OperationalNoticeBanner extends StatelessWidget {
  const OperationalNoticeBanner({
    super.key,
    required this.notice,
    required this.onDismiss,
  });

  final OperationalNotice notice;
  final VoidCallback onDismiss;

  /// Human-readable phase + kind + severity label so state is never conveyed
  /// by colour alone.
  static String statusLabel(OperationalNotice notice) {
    final phase = switch (notice.phase) {
      OperationalNoticePhase.resolved => 'Resolved',
      OperationalNoticePhase.scheduled =>
        notice.kind == OperationalNoticeKind.maintenance
            ? 'Scheduled maintenance'
            : 'Scheduled notice',
      OperationalNoticePhase.active => switch (notice.kind) {
          OperationalNoticeKind.incident => 'Active incident',
          OperationalNoticeKind.maintenance => 'Active maintenance',
          OperationalNoticeKind.resolved => 'Resolved',
        },
    };
    final severity = switch (notice.severity) {
      OperationalNoticeSeverity.critical => 'Critical',
      OperationalNoticeSeverity.warning => 'Warning',
      OperationalNoticeSeverity.info => 'Info',
    };
    return '$phase · $severity';
  }

  /// Formats an optional UTC maintenance/incident window clearly in UTC.
  static String? formatWindow(DateTime? startsAt, DateTime? endsAt) {
    if (startsAt == null && endsAt == null) return null;
    if (startsAt != null && endsAt != null) {
      final startUtc = startsAt.toUtc();
      final endUtc = endsAt.toUtc();
      final sameDay = startUtc.year == endUtc.year &&
          startUtc.month == endUtc.month &&
          startUtc.day == endUtc.day;
      if (sameDay) {
        return 'Window: ${_formatDate(startUtc)} ${_formatTime(startUtc)}–${_formatTime(endUtc)} UTC';
      }
      return 'Window: ${_formatDateTime(startUtc)} – ${_formatDateTime(endUtc)} UTC';
    }
    if (startsAt != null) {
      return 'Started: ${_formatDateTime(startsAt.toUtc())} UTC';
    }
    return 'Until: ${_formatDateTime(endsAt!.toUtc())} UTC';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  static String _formatDate(DateTime utc) =>
      '${utc.year}-${_two(utc.month)}-${_two(utc.day)}';

  static String _formatTime(DateTime utc) =>
      '${_two(utc.hour)}:${_two(utc.minute)}';

  static String _formatDateTime(DateTime utc) =>
      '${_formatDate(utc)} ${_formatTime(utc)}';

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (accent, icon) = switch (notice.phase) {
      OperationalNoticePhase.resolved => (c.infoText, AtomicIcons.circleCheck),
      _ => switch (notice.severity) {
          OperationalNoticeSeverity.critical => (
              c.dangerText,
              AtomicIcons.alertCircle,
            ),
          OperationalNoticeSeverity.warning => (
              c.accentText,
              AtomicIcons.alertTriangle,
            ),
          OperationalNoticeSeverity.info => (
              c.infoText,
              AtomicIcons.infoCircle,
            ),
        },
    };
    final label = statusLabel(notice);
    final window = formatWindow(notice.startsAt, notice.endsAt);
    final borderColor = notice.severity == OperationalNoticeSeverity.critical &&
            notice.phase != OperationalNoticePhase.resolved
        ? c.dangerText
        : c.outlineStrong;

    return Semantics(
      container: true,
      liveRegion: notice.severity == OperationalNoticeSeverity.critical &&
          notice.phase == OperationalNoticePhase.active,
      child: DecoratedBox(
        key: ValueKey('operational-notice-${notice.dismissKey}'),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: AtomicRadius.mediumAll,
          border: Border.all(color: borderColor),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AtomicSpace.x3,
            AtomicSpace.x2,
            AtomicSpace.x2,
            AtomicSpace.x3,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ExcludeSemantics(
                    child: Icon(icon, size: 20, color: accent),
                  ),
                  const SizedBox(width: AtomicSpace.x2),
                  Expanded(
                    child: Text(
                      label,
                      style: AtomicType.labelMedium.copyWith(
                        color: accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: AtomicSpace.x1),
                  AtomicIconButton(
                    icon: AtomicIcons.x,
                    tooltip: 'Dismiss notice',
                    semanticsLabel: 'Dismiss notice: ${notice.title}',
                    onCard: true,
                    onPressed: onDismiss,
                  ),
                ],
              ),
              const SizedBox(height: AtomicSpace.x1),
              Padding(
                padding: const EdgeInsets.only(right: AtomicSpace.x1),
                child: Text(
                  notice.title,
                  style: AtomicType.titleMedium.copyWith(color: c.textPrimary),
                ),
              ),
              const SizedBox(height: AtomicSpace.x1),
              Padding(
                padding: const EdgeInsets.only(right: AtomicSpace.x1),
                child: Text(
                  notice.message,
                  style: AtomicType.bodySmall.copyWith(color: c.textSecondary),
                ),
              ),
              if (window != null) ...[
                const SizedBox(height: AtomicSpace.x1),
                Padding(
                  padding: const EdgeInsets.only(right: AtomicSpace.x1),
                  child: Text(
                    window,
                    style: AtomicType.numeric(AtomicType.bodySmall).copyWith(
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Vertical stack of active informational notices for Home. Renders nothing
/// when empty so Home layout and spacing remain unchanged.
class OperationalNoticeList extends StatelessWidget {
  const OperationalNoticeList({
    super.key,
    required this.notices,
    required this.onDismiss,
  });

  final List<OperationalNotice> notices;
  final void Function(OperationalNotice notice) onDismiss;

  @override
  Widget build(BuildContext context) {
    if (notices.isEmpty) return const SizedBox.shrink();
    final margin = AtomicSpace.screenMargin(MediaQuery.sizeOf(context).width);
    return Padding(
      key: const ValueKey('home-operational-notices'),
      padding: EdgeInsets.fromLTRB(margin, AtomicSpace.x2, margin, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < notices.length; i++) ...[
            if (i > 0) const SizedBox(height: AtomicSpace.x2),
            OperationalNoticeBanner(
              notice: notices[i],
              onDismiss: () => onDismiss(notices[i]),
            ),
          ],
        ],
      ),
    );
  }
}
