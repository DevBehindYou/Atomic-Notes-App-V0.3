import 'dart:math' as math;

import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/database/note_document.dart';
import 'package:atomic_notes/database/note_projection.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/chips/status_chip.dart';
import 'package:atomic_notes/ui/controls/atomic_checkbox.dart';
import 'package:atomic_notes/ui/motion/atomic_pressable.dart';
import 'package:atomic_notes/ui/rows/checklist_row.dart';
import 'package:flutter/material.dart';

/// A home note card (components spec, Note card; tokens, Note card colour
/// variants). Keeps public callbacks and [NoteProjection] reuse while moving
/// presentation onto `AtomicColors`, `AtomicType`, and `ChecklistRow`.
class NoteCard extends StatelessWidget {
  final Note note;
  final NoteProjection? projection;
  final bool selected;
  final bool selectionMode;
  final bool featured;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// Ticking a checklist row straight from the card.
  final void Function(int index) onToggleItem;

  const NoteCard({
    required this.note,
    this.projection,
    required this.selected,
    required this.selectionMode,
    required this.onTap,
    required this.onLongPress,
    required this.onToggleItem,
    this.featured = false,
    super.key,
  });

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _dateLabel(DateTime value) {
    final date = value.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final day = DateTime(date.year, date.month, date.day);
    String pad(int n) => n.toString().padLeft(2, '0');
    if (day == today) return 'Today ${pad(date.hour)}:${pad(date.minute)}';
    if (day == yesterday) return 'Yesterday';
    final stamp = '${_months[date.month - 1]} ${date.day}';
    return date.year == now.year ? stamp : '${date.year} $stamp';
  }

  String _cardSemanticsLabel(bool untitled) {
    final parts = <String>[
      untitled ? 'Untitled' : note.title,
      note.kind == NoteKind.todo ? 'To-do' : 'Note',
      if (note.pinned) 'Pinned',
      if (note.important) 'Important',
      if (note.dirty) 'Waiting to sync',
    ];
    return parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final light = c.brightness == Brightness.light;
    final bool untitled = note.title.trim().isEmpty;
    final document = projection ?? NoteProjection.fromNote(note);
    final mixedChecklist = note.kind == NoteKind.text &&
        (document.hasChecklist || NoteDocument.hasRichContent(note));

    final Color background;
    final Color titleColor;
    final Color bodyColor;
    final Color metaColor;
    final CheckboxTone pillTone;
    if (featured) {
      background = c.accent;
      titleColor = c.onAccent;
      bodyColor = c.onAccent;
      metaColor = c.onAccent;
      pillTone = CheckboxTone.featured;
    } else if (note.important) {
      background = c.inverseSurface;
      titleColor = c.importantTitle;
      bodyColor = c.onInverse;
      metaColor = c.onInverse;
      pillTone = CheckboxTone.important;
    } else {
      background = c.surface;
      titleColor = untitled ? c.textSecondary : c.textPrimary;
      bodyColor = c.textSecondary;
      metaColor = c.textSecondary;
      pillTone = CheckboxTone.standard;
    }

    final BoxBorder? border = selected
        ? Border.all(
            color: featured ? c.inverseSurface : c.accent,
            width: 2,
          )
        : (!featured && !note.important && light)
            ? Border.all(color: c.outline)
            : null;

    final Widget cardSurface = DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: AtomicRadius.largeAll,
        border: border,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AtomicSpace.cardPadding,
          vertical: featured ? AtomicSpace.x3 : AtomicSpace.cardPadding,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    untitled ? 'Untitled' : note.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: (featured
                            ? AtomicType.titleLarge
                            : AtomicType.titleMedium)
                        .copyWith(color: titleColor),
                  ),
                ),
                if (selectionMode) ...[
                  const SizedBox(width: AtomicSpace.x2),
                  _SelectionBadge(
                    selected: selected,
                    featured: featured,
                    important: note.important,
                  ),
                ],
              ],
            ),
            if (mixedChecklist)
              _mixedContent(
                document,
                bodyColor: bodyColor,
                metaColor: metaColor,
                pillTone: pillTone,
              )
            else if (note.kind == NoteKind.todo)
              _checklist(metaColor: metaColor, pillTone: pillTone)
            else if (note.body.trim().isNotEmpty) ...[
              const SizedBox(height: AtomicSpace.x1),
              Text(
                note.body,
                maxLines: featured ? 3 : 6,
                overflow: TextOverflow.ellipsis,
                style: AtomicType.bodyMedium.copyWith(color: bodyColor),
              ),
            ],
            const SizedBox(height: AtomicSpace.x2),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AtomicSpace.x2,
                runSpacing: AtomicSpace.x1,
                children: [
                  Text(
                    _dateLabel(note.updatedAt),
                    style: AtomicType.bodySmall.copyWith(
                      color: metaColor,
                      fontFeatures: AtomicType.tabular,
                    ),
                  ),
                  if (note.important ||
                      note.pinned ||
                      note.dirty ||
                      ((note.kind == NoteKind.todo || mixedChecklist) &&
                          document.hasChecklist))
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AtomicSpace.x2,
                      runSpacing: AtomicSpace.x1,
                      children: [
                        if (note.important)
                          StatusChip(
                            'Imp',
                            tone: featured
                                ? StatusTone.inverse
                                : StatusTone.neutral,
                            icon: AtomicIcons.starFilled,
                          ),
                        if (note.pinned)
                          Icon(
                            AtomicIcons.pinFilled,
                            size: 16,
                            color: metaColor,
                            semanticLabel: 'Pinned',
                          ),
                        if (note.dirty)
                          Icon(
                            AtomicIcons.cloudUpload,
                            size: 16,
                            color: metaColor,
                            semanticLabel: 'Waiting to sync',
                          ),
                        if ((note.kind == NoteKind.todo || mixedChecklist) &&
                            document.hasChecklist)
                          Text(
                            '${document.doneCount}/${document.checklistCount}',
                            style: AtomicType.bodySmall.copyWith(
                              color: metaColor,
                              fontFeatures: AtomicType.tabular,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return Padding(
      // Home's grid sets spacing to gridGap - x1 so this bottom gap completes
      // the 12 dp vertical gap between rows.
      padding: const EdgeInsets.only(bottom: AtomicSpace.x1),
      child: AtomicPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        allowKeyboardLongPress: true,
        selected: selectionMode ? selected : null,
        semanticsLabel: _cardSemanticsLabel(untitled),
        borderRadius: AtomicRadius.largeAll,
        child: AnimatedScale(
          scale: selectionMode && selected ? 0.98 : 1.0,
          duration: AtomicMotion.move(context, AtomicMotion.quick),
          curve: AtomicMotion.standardCurve,
          child: cardSurface,
        ),
      ),
    );
  }

  Widget _mixedContent(
    NoteProjection document, {
    required Color bodyColor,
    required Color metaColor,
    required CheckboxTone pillTone,
  }) {
    final lines = document.previewLines;
    // Group adjacent photos only on the wide card. Keep document indices
    // intact so a checkbox after the photos still toggles the right item.
    String imageLabel(int start) {
      if (!featured) return 'Image';
      var end = start + 1;
      while (end < lines.length && lines[end].isImage) {
        end++;
      }
      return end == start + 1 ? 'Image' : '${end - start} images';
    }

    return Padding(
      padding: const EdgeInsets.only(top: AtomicSpace.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < lines.length && i < 4; i++)
            if (!featured ||
                i == 0 ||
                !lines[i].isImage ||
                !lines[i - 1].isImage)
              Padding(
                padding: const EdgeInsets.only(bottom: AtomicSpace.x1 + 2),
                child: lines[i].isImage
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            AtomicIcons.photo,
                            size: 18,
                            color: bodyColor,
                          ),
                          const SizedBox(width: AtomicSpace.x2),
                          Flexible(
                            child: Text(
                              imageLabel(i),
                              style: AtomicType.bodySmall.copyWith(
                                color: bodyColor,
                              ),
                            ),
                          ),
                        ],
                      )
                    : lines[i].isChecklist
                        ? _checklistPill(
                            index: i,
                            text: lines[i].text,
                            done: lines[i].done,
                            tone: pillTone,
                          )
                        : Text(
                            lines[i].text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AtomicType.bodyMedium.copyWith(
                              color: bodyColor,
                            ),
                          ),
              ),
          if (document.lineCount > 4)
            Text(
              '+${document.lineCount - 4} more',
              style: AtomicType.bodySmall.copyWith(color: metaColor),
            ),
        ],
      ),
    );
  }

  Widget _checklist({
    required Color metaColor,
    required CheckboxTone pillTone,
  }) {
    final rows = note.items.take(4).toList();
    if (rows.isEmpty) return const SizedBox.shrink();

    final Widget content = featured
        ? LayoutBuilder(
            builder: (context, constraints) {
              final double maxPillWidth = constraints.maxWidth.isFinite
                  ? math.min(260.0, constraints.maxWidth)
                  : 260.0;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (int i = 0; i < rows.length; i++) ...[
                      if (i > 0) const SizedBox(width: AtomicSpace.x2),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxPillWidth),
                        child: _checklistPill(
                          index: i,
                          text: rows[i].text,
                          done: rows[i].done,
                          tone: pillTone,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (int i = 0; i < rows.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: AtomicSpace.x1 + 2),
                  child: _checklistPill(
                    index: i,
                    text: rows[i].text,
                    done: rows[i].done,
                    tone: pillTone,
                  ),
                ),
            ],
          );

    return Padding(
      padding: const EdgeInsets.only(top: AtomicSpace.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          content,
          if (note.items.length > rows.length) ...[
            if (featured) const SizedBox(height: AtomicSpace.x1 + 2),
            Text(
              '+${note.items.length - rows.length} more',
              style: AtomicType.bodySmall.copyWith(color: metaColor),
            ),
          ],
        ],
      ),
    );
  }

  Widget _checklistPill({
    required int index,
    required String text,
    required bool done,
    required CheckboxTone tone,
  }) {
    final Widget pill = ChecklistRow(
      text: text,
      done: done,
      tone: tone,
      maxLines: 2,
      semanticsLabel:
          text.trim().isEmpty ? 'Checklist item ${index + 1}' : null,
      onToggle: selectionMode ? null : () => onToggleItem(index),
    );
    if (selectionMode) {
      // In selection mode the whole card handles taps, including over a pill.
      return ExcludeSemantics(child: pill);
    }
    return pill;
  }
}

class _SelectionBadge extends StatelessWidget {
  const _SelectionBadge({
    required this.selected,
    required this.featured,
    required this.important,
  });

  final bool selected;
  final bool featured;
  final bool important;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (selected) {
      final Color fill = featured ? c.inverseSurface : c.accent;
      final Color iconColor = featured ? c.onInverse : c.onAccent;
      return Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Icon(AtomicIcons.check, size: 16, color: iconColor),
      );
    }
    final Color ring = featured
        ? c.onAccent
        : important
            ? c.onInverse
            : c.outlineStrong;
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ring, width: 1.5),
      ),
    );
  }
}
