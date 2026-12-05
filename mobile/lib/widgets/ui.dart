/// The shared controls, ported from `webapp/components/ui/index.tsx` and the
/// `.sp-*` rules in `webapp/styles/spirit.css`.
///
/// One file, like the web's one module, and for the same reason AGENTS.md
/// gives: use what is here before adding a new one, and when a screen needs
/// its own treatment give it a variant rather than changing every consumer.
library;

import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// `.sp-button--*`.
enum SpiritButtonVariant { primary, secondary, ghost, quiet, danger }

enum SpiritButtonSize { sm, md, lg }

/// The product's button.
///
/// Flutter's own `FilledButton`/`OutlinedButton` are themed to match in
/// `app_theme.dart`, and this wraps them so the five variants, the three
/// sizes, the loading state and the press-scale all have one definition --
/// the web's `.sp-button` does the same across five classes.
class SpiritButton extends StatefulWidget {
  const SpiritButton({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = SpiritButtonVariant.primary,
    this.size = SpiritButtonSize.md,
    this.icon,
    this.trailingIcon,
    this.loading = false,
    this.loadingLabel,
    this.expand = false,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final SpiritButtonVariant variant;
  final SpiritButtonSize size;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool loading;

  /// What the label becomes while [loading]. The web writes 送出中… and
  /// 選題中… in place of the label rather than beside a spinner, so a caller
  /// says which.
  final String? loadingLabel;

  /// Fill the available width. The web gets this from the surrounding flex;
  /// here it has to be asked for.
  final bool expand;

  final String? semanticLabel;

  bool get _enabled => onPressed != null && !loading;

  @override
  State<SpiritButton> createState() => _SpiritButtonState();
}

class _SpiritButtonState extends State<SpiritButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.loading
        ? (widget.loadingLabel ?? widget.label)
        : widget.label;
    final fontSize = switch (widget.size) {
      SpiritButtonSize.sm => SpiritText.caption,
      SpiritButtonSize.md => SpiritText.small,
      SpiritButtonSize.lg => SpiritText.body,
    };
    final minHeight = switch (widget.size) {
      SpiritButtonSize.sm => SpiritSizes.controlSm,
      SpiritButtonSize.md => SpiritSizes.controlMd,
      SpiritButtonSize.lg => SpiritSizes.controlLg,
    };
    final padding = switch (widget.size) {
      SpiritButtonSize.sm => const EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 6,
      ),
      SpiritButtonSize.md => const EdgeInsets.symmetric(
        horizontal: 18,
        vertical: 9,
      ),
      SpiritButtonSize.lg => const EdgeInsets.symmetric(
        horizontal: 24,
        vertical: 11,
      ),
    };
    final iconSize = widget.size == SpiritButtonSize.sm
        ? SpiritSizes.iconSm
        : SpiritSizes.iconMd;

    final (background, foreground, border) = switch (widget.variant) {
      SpiritButtonVariant.primary => (
        SpiritColors.canopy,
        SpiritColors.onDark,
        null,
      ),
      SpiritButtonVariant.secondary => (
        SpiritColors.paper,
        SpiritColors.canopy,
        SpiritColors.line,
      ),
      SpiritButtonVariant.ghost => (
        Colors.transparent,
        SpiritColors.canopy,
        null,
      ),
      SpiritButtonVariant.quiet => (
        Colors.transparent,
        SpiritColors.muted,
        null,
      ),
      SpiritButtonVariant.danger => (
        SpiritColors.danger,
        SpiritColors.dangerOn,
        SpiritColors.danger,
      ),
    };

    final children = <Widget>[
      if (widget.icon != null) Icon(widget.icon, size: iconSize),
      Flexible(
        child: Text(
          label,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            height: SpiritText.leadingNormal,
            color: foreground,
          ),
        ),
      ),
      if (widget.trailingIcon != null)
        Icon(widget.trailingIcon, size: iconSize),
    ];

    Widget content = Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: padding,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        border: border == null ? null : Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: SpiritSpace.x2,
        children: children,
      ),
    );

    // `.sp-button:disabled { opacity: .45 }` and
    // `.sp-button:active { transform: scale(.98) }`.
    content = Opacity(
      opacity: widget._enabled ? 1 : 0.45,
      child: AnimatedScale(
        scale: _pressed && widget._enabled ? 0.98 : 1,
        duration: SpiritMotion.reducedMotion(context)
            ? Duration.zero
            : SpiritMotion.standard,
        curve: SpiritMotion.easeStandard,
        child: content,
      ),
    );

    return Semantics(
      button: true,
      enabled: widget._enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(SpiritRadius.control),
          child: InkWell(
            onTap: widget._enabled ? widget.onPressed : null,
            borderRadius: BorderRadius.circular(SpiritRadius.control),
            overlayColor: WidgetStatePropertyAll(
              foreground.withValues(alpha: 0.08),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// `.sp-card`: a paper surface with the line border and the card radius.
class SpiritCard extends StatelessWidget {
  const SpiritCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(SpiritSpace.x4),
    this.color = SpiritColors.paper,
    this.radius = SpiritRadius.card,
    this.border = true,
    this.shadow,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final double radius;
  final bool border;
  final List<BoxShadow>? shadow;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final decorated = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: border ? Border.all(color: SpiritColors.line) : null,
        boxShadow: shadow,
      ),
      child: child,
    );
    if (onTap == null) return decorated;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: decorated,
      ),
    );
  }
}

/// `.sp-panel`: the wider surface a whole section sits in.
class SpiritPanel extends StatelessWidget {
  const SpiritPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(SpiritSpace.x6),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: SpiritColors.paper,
      borderRadius: BorderRadius.circular(SpiritRadius.panel),
      border: Border.all(color: SpiritColors.line),
      boxShadow: SpiritShadow.card,
    ),
    child: child,
  );
}

/// `.sp-badge--*`.
enum SpiritBadgeTone { neutral, growth, complete, danger, info }

class SpiritBadge extends StatelessWidget {
  const SpiritBadge(
    this.label, {
    super.key,
    this.tone = SpiritBadgeTone.neutral,
  });

  final String label;
  final SpiritBadgeTone tone;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (tone) {
      SpiritBadgeTone.neutral => (SpiritColors.mist, SpiritColors.inkSoft),
      SpiritBadgeTone.growth => (SpiritColors.goldSoft, SpiritColors.goldInk),
      SpiritBadgeTone.complete => (
        SpiritColors.successSoft,
        SpiritColors.successText,
      ),
      SpiritBadgeTone.danger => (
        SpiritColors.dangerSoft,
        SpiritColors.dangerText,
      ),
      SpiritBadgeTone.info => (SpiritColors.infoSoft, SpiritColors.infoText),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(SpiritRadius.pill),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: SpiritText.caption,
          fontWeight: FontWeight.w700,
          color: foreground,
        ),
      ),
    );
  }
}

/// The question-metadata chip, ported from `webapp/components/Chip.tsx`.
///
/// The four tones are a set: a type, an exam, a concept and a tag chip
/// appear in one row on a question card, and they are picked to be told
/// apart at this size.
enum ChipTone { type, exam, concept, tag }

class SpiritChip extends StatelessWidget {
  const SpiritChip(this.label, {super.key, required this.tone});

  final String label;
  final ChipTone tone;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (tone) {
      ChipTone.type => (SpiritColors.badgeType, SpiritColors.badgeTypeText),
      ChipTone.exam => (SpiritColors.badgeExam, SpiritColors.badgeExamText),
      ChipTone.concept => (
        SpiritColors.badgeConcept,
        SpiritColors.badgeConceptText,
      ),
      ChipTone.tag => (SpiritColors.badgeTag, SpiritColors.badgeTagText),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(SpiritRadius.small),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: SpiritText.caption,
          fontWeight: FontWeight.w600,
          height: SpiritText.leadingNormal,
          color: foreground,
        ),
      ),
    );
  }
}

/// `.sp-progress`: a 1-unit-high track with a teal fill.
class SpiritProgress extends StatelessWidget {
  const SpiritProgress({
    super.key,
    required this.value,
    required this.max,
    required this.label,
    this.height = 8,
    this.fill = SpiritColors.teal,
    this.track = SpiritColors.mist,
  });

  final num value;
  final num max;

  /// For the screen reader. Required rather than optional, the way the web's
  /// `Progress` requires `aria-label`.
  final String label;

  final double height;
  final Color fill;
  final Color track;

  @override
  Widget build(BuildContext context) {
    final safeMax = max <= 0 ? 1 : max;
    final ratio = (value / safeMax).clamp(0.0, 1.0);
    return Semantics(
      label: label,
      value: '${(ratio * 100).round()}%',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(SpiritRadius.pill),
        child: Stack(
          children: [
            Container(height: height, color: track),
            AnimatedFractionallySizedBox(
              widthFactor: ratio,
              duration: SpiritMotion.reducedMotion(context)
                  ? Duration.zero
                  : SpiritMotion.progress,
              curve: SpiritMotion.easeEmphasized,
              alignment: Alignment.centerLeft,
              child: Container(height: height, color: fill),
            ),
          ],
        ),
      ),
    );
  }
}

/// `.sp-tabs`: independent dark-teal capsules with tab semantics.
///
/// The box screen's three tabs and the history screen's two use this. The
/// web gives them arrow-key navigation; here the equivalent is that each
/// capsule is its own button in the traversal order, which is what a screen
/// reader on a phone expects.
class SpiritTabs<T> extends StatelessWidget {
  const SpiritTabs({
    super.key,
    required this.value,
    required this.onChanged,
    required this.items,
    required this.label,
  });

  final T value;
  final ValueChanged<T> onChanged;
  final List<({T value, String label, IconData? icon})> items;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: label,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: SpiritSpace.x2,
        children: [
          for (final item in items)
            _TabCapsule(
              label: item.label,
              icon: item.icon,
              selected: item.value == value,
              onTap: () => onChanged(item.value),
            ),
        ],
      ),
    ),
  );
}

class _TabCapsule extends StatelessWidget {
  const _TabCapsule({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: Material(
      color: selected ? SpiritColors.canopy : SpiritColors.paper,
      borderRadius: BorderRadius.circular(SpiritRadius.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(SpiritRadius.pill),
        child: Container(
          constraints: const BoxConstraints(minHeight: SpiritSizes.controlMd),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(SpiritRadius.pill),
            border: Border.all(
              color: selected ? SpiritColors.canopy : SpiritColors.line,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: SpiritSpace.x2,
            children: [
              if (icon != null)
                Icon(
                  icon,
                  size: SpiritSizes.iconSm,
                  color: selected ? SpiritColors.gold : SpiritColors.muted,
                ),
              Text(
                label,
                style: TextStyle(
                  fontSize: SpiritText.small,
                  fontWeight: FontWeight.w700,
                  color: selected ? SpiritColors.onDark : SpiritColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// `.sp-section-heading`: an icon, a title, and an optional trailing action.
class SectionHeading extends StatelessWidget {
  const SectionHeading({
    super.key,
    required this.title,
    this.icon,
    this.trailing,
    this.subtitle,
  });

  final String title;
  final IconData? icon;
  final Widget? trailing;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x1,
    children: [
      Row(
        spacing: SpiritSpace.x2,
        children: [
          if (icon != null)
            Icon(icon, size: SpiritSizes.iconMd, color: SpiritColors.leaf),
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
          if (trailing != null) trailing!,
        ],
      ),
      if (subtitle != null)
        Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

/// `.ui-page-header`: the title and subtitle at the top of a screen.
class PageHeading extends StatelessWidget {
  const PageHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.actions,
  });

  final String title;
  final String? subtitle;
  final Widget? actions;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x2,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          if (actions != null) actions!,
        ],
      ),
      if (subtitle != null)
        Text(
          subtitle!,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
        ),
    ],
  );
}

/// `.ui-state--loading`.
class LoadingState extends StatelessWidget {
  const LoadingState({super.key, this.label = '載入中…'});

  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: SpiritSpace.x12),
      child: Column(
        spacing: SpiritSpace.x3,
        children: [
          const SizedBox(
            width: SpiritSizes.iconLg,
            height: SpiritSizes.iconLg,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
  );
}

/// `.ui-state--error`, with the retry an app needs and a page reload stands
/// in for on the web.
class ErrorStateView extends StatelessWidget {
  const ErrorStateView({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(SpiritSpace.x4),
      decoration: BoxDecoration(
        color: SpiritColors.dangerSoft,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        border: Border.all(color: SpiritColors.danger.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x3,
        children: [
          Text(
            message,
            style: const TextStyle(
              fontSize: SpiritText.small,
              height: SpiritText.leadingRelaxed,
              color: SpiritColors.dangerText,
            ),
          ),
          if (onRetry != null)
            SpiritButton(
              label: '重新載入',
              variant: SpiritButtonVariant.secondary,
              size: SpiritButtonSize.sm,
              onPressed: onRetry,
            ),
        ],
      ),
    ),
  );
}

/// `.ui-state--empty`.
class EmptyStateView extends StatelessWidget {
  const EmptyStateView({
    super.key,
    required this.message,
    this.icon,
    this.action,
  });

  final String message;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(
      vertical: SpiritSpace.x12,
      horizontal: SpiritSpace.x4,
    ),
    child: Column(
      spacing: SpiritSpace.x3,
      children: [
        if (icon != null)
          Icon(icon, size: SpiritSizes.iconXl, color: SpiritColors.disabled),
        Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (action != null) action!,
      ],
    ),
  );
}

/// A notice box in one of the semantic tones -- the web's `--color-info-*`,
/// `--color-warning-*` and friends as a widget.
enum NoticeTone { info, warning, success, danger }

class NoticeBox extends StatelessWidget {
  const NoticeBox({
    super.key,
    required this.child,
    this.tone = NoticeTone.info,
    this.icon,
    this.title,
  });

  final Widget child;
  final NoticeTone tone;
  final IconData? icon;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final (background, border, text) = switch (tone) {
      NoticeTone.info => (
        SpiritColors.infoSoft,
        SpiritColors.infoBorder,
        SpiritColors.infoText,
      ),
      NoticeTone.warning => (
        SpiritColors.warningSoft,
        SpiritColors.warningBorder,
        SpiritColors.warningText,
      ),
      NoticeTone.success => (
        SpiritColors.successSoft,
        SpiritColors.successBorder,
        SpiritColors.successText,
      ),
      NoticeTone.danger => (
        SpiritColors.dangerSoft,
        SpiritColors.danger,
        SpiritColors.dangerText,
      ),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(SpiritSpace.x4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        border: Border.all(color: border),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontSize: SpiritText.small,
          height: SpiritText.leadingRelaxed,
          color: text,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x3,
          children: [
            if (icon != null) Icon(icon, size: SpiritSizes.iconMd, color: text),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: SpiritSpace.x1,
                children: [
                  if (title != null)
                    Text(
                      title!,
                      style: TextStyle(
                        fontSize: SpiritText.small,
                        fontWeight: FontWeight.w700,
                        color: text,
                      ),
                    ),
                  child,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `components/Pagination.tsx`: 上一頁 / 第 n / m 頁 / 下一頁.
///
/// Renders nothing when there is one page or none, exactly as the web's
/// early return does -- a disabled pair of buttons under a short list is
/// noise.
///
/// Numbered page buttons are deliberately not offered. Every list that uses
/// this is in time order with the newest first, so a reader moves outward
/// from where they are; a row of numbers would need the full page count to
/// be meaningful and would not fit a phone's width at twenty pages.
class SpiritPager extends StatelessWidget {
  const SpiritPager({
    super.key,
    required this.page,
    required this.totalPages,
    required this.onChange,
    this.busy = false,
  });

  final int page;
  final int totalPages;
  final void Function(int page) onChange;

  /// Both buttons off while the page being asked for is in flight, so a
  /// second tap cannot queue a third page.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (totalPages <= 1) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: SpiritSpace.x4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: SpiritSpace.x3,
        children: [
          SpiritButton(
            label: '← 上一頁',
            variant: SpiritButtonVariant.secondary,
            size: SpiritButtonSize.sm,
            onPressed: busy || page <= 1 ? null : () => onChange(page - 1),
          ),
          Text(
            '第 $page / $totalPages 頁',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          SpiritButton(
            label: '下一頁 →',
            variant: SpiritButtonVariant.secondary,
            size: SpiritButtonSize.sm,
            onPressed: busy || page >= totalPages
                ? null
                : () => onChange(page + 1),
          ),
        ],
      ),
    );
  }
}

/// A dialog in the product's own dress, standing in for `.sp-modal`.
///
/// `showDialog` with the themed shape, and the web's header -- a title and a
/// quiet close button. The focus trap the web builds by hand is Flutter's by
/// default, and `barrierDismissible` is the backdrop click.
Future<T?> showSpiritDialog<T>({
  required BuildContext context,
  required String title,
  required Widget Function(BuildContext context) builder,
  List<Widget> Function(BuildContext context)? actions,
  bool dismissible = true,
}) => showDialog<T>(
  context: context,
  barrierDismissible: dismissible,
  barrierColor: SpiritColors.overlay,
  builder: (context) => AlertDialog(
    title: Row(
      children: [
        Expanded(child: Text(title)),
        if (dismissible)
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close, size: SpiritSizes.iconMd),
            color: SpiritColors.muted,
            tooltip: '關閉視窗',
          ),
      ],
    ),
    titlePadding: const EdgeInsets.only(
      left: SpiritSpace.x6,
      right: SpiritSpace.x2,
      top: SpiritSpace.x4,
    ),
    contentPadding: const EdgeInsets.fromLTRB(
      SpiritSpace.x6,
      SpiritSpace.x3,
      SpiritSpace.x6,
      SpiritSpace.x4,
    ),
    content: SingleChildScrollView(child: builder(context)),
    actions: actions?.call(context),
    actionsPadding: const EdgeInsets.fromLTRB(
      SpiritSpace.x4,
      0,
      SpiritSpace.x4,
      SpiritSpace.x4,
    ),
  ),
);

/// The page body's horizontal inset and maximum width, in one place.
///
/// A phone never reaches `--container-site`, but a tablet and a foldable do,
/// and content stretched to the glass is the one way this layout looks
/// wrong on a big screen.
class PageBody extends StatelessWidget {
  const PageBody({
    super.key,
    required this.child,
    this.vertical = SpiritSpace.x6,
  });

  final Widget child;
  final double vertical;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: SpiritSpace.containerSite),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: Breakpoints.gutter(context),
          vertical: vertical,
        ),
        child: child,
      ),
    ),
  );
}
