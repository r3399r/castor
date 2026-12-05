import 'package:flutter/material.dart';

import '../core/shared_filters.dart';
import '../theme/tokens.dart';
import 'ui.dart';

/// The four-level filter the two 作答記錄 tabs share --
/// `webapp/app/reply/FilterPanel.tsx`.
///
/// Shown once above both tabs, so picking a filter applies to both lists at
/// once instead of each tab needing its own selection.
///
/// **The exam family heading is not itself selectable.** It is not a query
/// condition -- [QueryFilters] carries category, subject, exam and tag -- so
/// making it an option would leave 清空篩選 and 「有在篩選」 having to
/// account for a state that changes no results.
class FilterPanel extends StatelessWidget {
  const FilterPanel({super.key, required this.filters, required this.disabled});

  final SharedFilters filters;

  /// True while either list is in flight. The web disables the whole panel
  /// then, and the reason is the same here: a second pick mid-fetch files a
  /// second request whose answer may arrive first.
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final groups = filters.categoryGroups;
    final dimensions = [...filters.dimensions]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final visibleOptions = filters.visibleOptionsByDimension;
    final subjects = filters.filteredSubjects;

    return Container(
      padding: const EdgeInsets.all(SpiritSpace.x4),
      decoration: BoxDecoration(
        color: SpiritColors.paper,
        borderRadius: BorderRadius.circular(SpiritRadius.panel),
        border: Border.all(color: SpiritColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x4,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '篩選條件',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (filters.hasActiveFilters)
                SpiritButton(
                  label: '清空篩選',
                  icon: Icons.close,
                  variant: SpiritButtonVariant.secondary,
                  size: SpiritButtonSize.sm,
                  onPressed: disabled ? null : filters.clear,
                ),
            ],
          ),

          // 類別, under the exam family they belong to.
          for (final group in groups)
            _Row(
              label: group.kind.name,
              children: [
                for (final category in group.categories)
                  _Pill(
                    label: category.name,
                    tone: _PillTone.category,
                    selected: filters.categoryId == category.id,
                    onTap: disabled
                        ? null
                        : () => filters.selectCategory(category.id),
                  ),
              ],
            ),

          // 篩選維度, which depend on the category.
          if (filters.categoryId != null)
            for (final dimension in dimensions)
              _Row(
                label: dimension.name,
                children: [
                  for (final option
                      in visibleOptions[dimension.id] ?? dimension.options)
                    _Pill(
                      label: option.name,
                      tone: _PillTone.dimension,
                      selected:
                          filters.optionByDimension[dimension.id] == option.id,
                      onTap: disabled
                          ? null
                          : () => filters.toggleFilterOption(
                              dimension.id,
                              option.id,
                            ),
                    ),
                ],
              ),

          // 科目. Headed like the level above it: four levels of which two
          // carried a heading and two did not read as having no hierarchy
          // at all.
          if (filters.categoryId != null && subjects.isNotEmpty)
            _Row(
              label: '科目',
              children: [
                for (final subject in subjects)
                  _Pill(
                    label: subject.name,
                    tone: _PillTone.subject,
                    selected: filters.subjectId == subject.id,
                    onTap: disabled
                        ? null
                        : () => filters.selectSubject(subject.id),
                  ),
              ],
            ),

          if (filters.subjectId != null && filters.exams.isNotEmpty)
            _Row(
              label: '試卷（可複選）',
              children: [
                for (final exam in filters.exams)
                  _Pill(
                    label: exam.name,
                    tone: _PillTone.exam,
                    selected: filters.examIds.contains(exam.id),
                    onTap: disabled ? null : () => filters.toggleExam(exam.id),
                  ),
              ],
            ),

          if (filters.subjectId != null && filters.tags.isNotEmpty)
            _Row(
              label: '標籤（可複選）',
              children: [
                for (final tag in filters.tags)
                  _Pill(
                    label: tag.name,
                    tone: _PillTone.tag,
                    selected: filters.tagIds.contains(tag.id),
                    onTap: disabled ? null : () => filters.toggleTag(tag.id),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// One labelled row of pills.
///
/// The label is above the pills rather than beside them: on a phone a
/// 「試卷（可複選）」 label in the same row would leave the pills about half
/// the width, and these wrap to three lines as it is.
class _Row extends StatelessWidget {
  const _Row({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x2,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelSmall),
      Wrap(
        spacing: SpiritSpace.x2,
        runSpacing: SpiritSpace.x2,
        children: children,
      ),
    ],
  );
}

/// The four levels each carry their own tint, as the web's four pill classes
/// do: in a stack of wrapped rows the colour is what says which level a pill
/// belongs to once the rows have wrapped past their label.
enum _PillTone { category, dimension, subject, exam, tag }

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.tone,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final _PillTone tone;
  final bool selected;

  /// Null disables the pill -- while a list is in flight, or while the panel
  /// is waiting on a catalogue.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (tone) {
      _PillTone.category => (SpiritColors.mist, SpiritColors.forest),
      _PillTone.dimension => (SpiritColors.infoSoft, SpiritColors.infoText),
      _PillTone.subject => (SpiritColors.badgeType, SpiritColors.badgeTypeText),
      _PillTone.exam => (SpiritColors.badgeExam, SpiritColors.badgeExamText),
      _PillTone.tag => (SpiritColors.badgeTag, SpiritColors.badgeTagText),
    };

    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: selected ? SpiritColors.forest : background,
        borderRadius: BorderRadius.circular(SpiritRadius.pill),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(SpiritRadius.pill),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: SpiritSpace.x3,
              vertical: SpiritSpace.x2,
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: SpiritText.small,
                fontWeight: FontWeight.w600,
                color: selected ? SpiritColors.onDark : foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
