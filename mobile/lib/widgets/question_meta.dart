library;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/tokens.dart';
import 'ui.dart';

/// The controls and badges that sit on a question card.
///
/// `DifficultyStars`, `DiscussionLink` and the shared `.discussion-link` /
/// `.question-report-button` appearance from `spirit.css`. The report dialog
/// itself is in `question_report.dart`, because it owns state.

/// 難易度：★★★☆☆, with half stars.
///
/// `value` is 1-10 as the API sends it (`adjustedDifficulty`), shown out of
/// five -- so the fill is `value / 2` and a star can be partly filled. The
/// web clips a filled star over an empty one at a fractional width, and this
/// does the same with a `ShaderMask`, because a half star is the common case
/// and rounding it would lose the only resolution this display has.
class DifficultyStars extends StatelessWidget {
  const DifficultyStars({
    super.key,
    required this.value,
    this.tone = StarTone.forest,
  });

  final double value;
  final StarTone tone;

  @override
  Widget build(BuildContext context) {
    final filled = (value / 2).clamp(0.0, 5.0);
    final (empty, full) = switch (tone) {
      StarTone.forest => (const Color(0xFFE8DDD0), const Color(0xFFD98A2B)),
      StarTone.defaultTone => (
        const Color(0xFFDBD0C8),
        const Color(0xFF5B7FC4),
      ),
    };

    return Semantics(
      label: '難度 $filled/5',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: SpiritSpace.x1,
        children: [
          const Text(
            '難易度：',
            style: TextStyle(
              fontSize: SpiritText.caption,
              fontWeight: FontWeight.w500,
              color: SpiritColors.mutedSoft,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 5; i++)
                _Star(
                  fraction: (filled - i).clamp(0.0, 1.0),
                  empty: empty,
                  full: full,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

enum StarTone { forest, defaultTone }

class _Star extends StatelessWidget {
  const _Star({
    required this.fraction,
    required this.empty,
    required this.full,
  });

  final double fraction;
  final Color empty;
  final Color full;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: SpiritSizes.iconMd,
    height: SpiritSizes.iconMd,
    child: Stack(
      children: [
        Icon(Icons.star_rounded, size: SpiritSizes.iconMd, color: empty),
        if (fraction > 0)
          ClipRect(
            clipper: _FractionClipper(fraction),
            child: Icon(
              Icons.star_rounded,
              size: SpiritSizes.iconMd,
              color: full,
            ),
          ),
      ],
    ),
  );
}

class _FractionClipper extends CustomClipper<Rect> {
  const _FractionClipper(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_FractionClipper oldClipper) =>
      oldClipper.fraction != fraction;
}

/// Link to the Facebook post a question was published as.
///
/// Takes the raw `fbPostId` rather than a finished URL so the URL shape
/// lives in exactly one place: on the web it was previously rebuilt by hand
/// at every call site, and a question whose id is not in Facebook's
/// `{pageId}_{postId}` form produced a link to `.../undefined` at some of
/// them and nothing at others.
///
/// `fbPostId` is only ever set on a top-level question -- a 題組 and its
/// children are posted as one image and the id is written back to the parent
/// -- so callers pass the parent's value for a group.
class DiscussionLink extends StatelessWidget {
  const DiscussionLink({
    super.key,
    required this.fbPostId,
    this.expand = false,
  });

  final String? fbPostId;

  /// Full width, which is what the web's mobile breakpoint does to it.
  final bool expand;

  static Uri? toUrl(String? fbPostId) {
    if (fbPostId == null || fbPostId.isEmpty) return null;
    final parts = fbPostId.split('_');
    if (parts.length < 2 || parts[0].isEmpty || parts[1].isEmpty) return null;
    // `m.facebook.com`, as the web uses: it is the mobile post view, which
    // is also the right target when the link opens in a phone browser or
    // hands off to the Facebook app.
    return Uri.parse('https://m.facebook.com/${parts[0]}/posts/${parts[1]}');
  }

  @override
  Widget build(BuildContext context) {
    final url = toUrl(fbPostId);
    // Shown disabled rather than hidden: the question simply has not been
    // posted yet, and a button that appears and disappears between cards
    // reads as a glitch rather than as a state.
    return QuestionFootButton(
      label: '討論區',
      icon: Icons.open_in_new,
      expand: expand,
      onPressed: url == null
          ? null
          : () => launchUrl(url, mode: LaunchMode.externalApplication),
    );
  }
}

/// The shared appearance of the two controls at the foot of a question card.
///
/// One definition for both, as `spirit.css` has: they are adjacent, so a
/// second definition would read as a mistake the first time the two drifted.
class QuestionFootButton extends StatelessWidget {
  const QuestionFootButton({
    super.key,
    required this.label,
    required this.icon,
    this.onPressed,
    this.expand = false,
  });

  final String label;
  final IconData icon;

  /// Null draws the control disabled, at 40% opacity, rather than removing
  /// it.
  final VoidCallback? onPressed;

  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final content = Container(
      constraints: const BoxConstraints(minHeight: SpiritSizes.controlMd),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: SpiritColors.paper,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        border: Border.all(color: SpiritColors.questionFootBorder),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 6,
        children: [
          Icon(
            icon,
            size: SpiritSizes.iconSm,
            color: SpiritColors.questionFootText,
          ),
          Text(
            label,
            style: const TextStyle(
              fontSize: SpiritText.small,
              fontWeight: FontWeight.w600,
              color: SpiritColors.questionFootText,
            ),
          ),
        ],
      ),
    );

    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: Semantics(
        button: true,
        enabled: enabled,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(SpiritRadius.control),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(SpiritRadius.control),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// The 答對了／部分答對／答錯了 notice under a graded question.
///
/// Three states rather than two, for the reason `score_outcome.dart` gives:
/// a MULTIPLE or CLOZE answer can be partly right, and calling that 答對了
/// while the backend files the question in 錯題本 is the contradiction those
/// states exist to remove.
class OutcomeBadge extends StatelessWidget {
  const OutcomeBadge({super.key, required this.outcome});

  final ScoreOutcomeTone outcome;

  @override
  Widget build(BuildContext context) {
    final (background, text, icon, label) = switch (outcome) {
      ScoreOutcomeTone.correct => (
        SpiritColors.successSoft,
        SpiritColors.successText,
        Icons.check_rounded,
        '答對了！',
      ),
      ScoreOutcomeTone.partial => (
        SpiritColors.warningSoft,
        SpiritColors.warningText,
        Icons.remove_rounded,
        '部分答對',
      ),
      ScoreOutcomeTone.wrong => (
        SpiritColors.dangerSoft,
        SpiritColors.dangerText,
        Icons.close_rounded,
        '答錯了',
      ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(color: background, shape: BoxShape.circle),
          child: Icon(icon, size: 12, color: text),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: SpiritText.small,
            fontWeight: FontWeight.w700,
            color: text,
          ),
        ),
      ],
    );
  }
}

/// The tone [OutcomeBadge] paints. A mirror of `ScoreOutcome` kept separate
/// so this file does not depend on the scoring rules it only displays.
enum ScoreOutcomeTone { correct, partial, wrong }

/// A metadata row for a question: its type, exams, concepts and tags, as
/// chips.
///
/// The concepts are printed as 群組-觀念 when the two names differ and as the
/// bare name when they are the same, which is what the web does -- a concept
/// group with one concept in it would otherwise read as 等差數列-等差數列.
class QuestionChips extends StatelessWidget {
  const QuestionChips({
    super.key,
    required this.typeLabel,
    this.exams = const [],
    this.concepts = const [],
    this.tags = const [],
  });

  final String typeLabel;
  final List<String> exams;

  /// Already formatted by the caller, which has the group name to hand.
  final List<String> concepts;
  final List<String> tags;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: SpiritSpace.x2,
    runSpacing: SpiritSpace.x2,
    children: [
      SpiritChip(typeLabel, tone: ChipTone.type),
      for (final exam in exams) SpiritChip(exam, tone: ChipTone.exam),
      for (final concept in concepts)
        SpiritChip(concept, tone: ChipTone.concept),
      for (final tag in tags) SpiritChip(tag, tone: ChipTone.tag),
    ],
  );
}
