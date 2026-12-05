import 'package:flutter/widgets.dart';

/// The shared visual vocabulary, ported from `webapp/styles/tokens.css`.
///
/// One file, named the same way the CSS custom properties are, so a value
/// can be compared with its web counterpart by reading rather than by
/// guessing which hex belongs to which name. The old `app_theme.dart` in
/// this project held a different palette entirely -- the pre-redesign
/// Tailwind beige and blue -- which is how a mobile app that was never
/// opened beside the web one came to look like a different product.
///
/// What is **not** ported: the parts of the CSS that only mean something to
/// a browser. Breakpoints become [Breakpoints] below, because a phone is
/// always under the first one and the layouts that matter here are the
/// mobile ones. The z-index ladder is gone: Flutter orders by paint, and a
/// number would be a comment pretending to be code.
class SpiritColors {
  const SpiritColors._();

  // Text
  static const ink = Color(0xFF223E39);
  static const inkSoft = Color(0xFF43564F);
  static const muted = Color(0xFF587069);
  static const mutedSoft = Color(0xFF788A83);
  static const disabled = Color(0xFF91A099);

  // Greens
  static const forest = Color(0xFF173F3A);
  static const canopy = Color(0xFF234B43);
  static const deep = Color(0xFF102F2E);
  static const teal = Color(0xFF227578);
  static const tealHover = Color(0xFF195E62);
  static const leaf = Color(0xFF507346);

  // Gold
  static const gold = Color(0xFFE1C77A);
  static const goldHover = Color(0xFFE3B84F);
  static const goldInk = Color(0xFF66532C);
  static const goldSoft = Color(0xFFFAF6E7);

  static const coral = Color(0xFFD7654F);

  // Surfaces
  static const cream = Color(0xFFF6F4E9);
  static const paper = Color(0xFFFFFDF8);
  static const mist = Color(0xFFE8EEE6);
  static const line = Color(0xFFD4DED0);
  static const onDark = Color(0xFFF8F5E8);

  // Semantic
  static const danger = Color(0xFFD7654F);
  static const dangerSoft = Color(0xFFFBECE7);
  static const dangerText = Color(0xFF963B28);
  static const dangerHover = Color(0xFFBE503D);
  static const dangerOn = Color(0xFFFFFFFF);
  static const success = Color(0xFF10B85A);
  static const successSoft = Color(0xFFE9F8EF);
  static const successText = Color(0xFF0D6B38);
  static const successBorder = Color(0xFFD5EAD9);
  static const warning = gold;
  static const warningSoft = goldSoft;
  static const warningText = goldInk;
  static const warningBorder = goldHover;
  static const info = teal;
  static const infoSoft = Color(0xFFE7F1F0);
  static const infoText = forest;
  static const infoBorder = Color(0xFFB9D3CF);

  /// Question metadata badges: distinct hues with restrained saturation.
  /// The four are a set -- a type, an exam, a concept and a tag chip appear
  /// in one row, so they are picked to be told apart at chip size.
  static const badgeType = Color(0xFFDCE8E2);
  static const badgeTypeText = Color(0xFF31594F);
  static const badgeExam = Color(0xFFDCEACB);
  static const badgeExamText = Color(0xFF3F672F);
  static const badgeConcept = Color(0xFFD5E9EC);
  static const badgeConceptText = Color(0xFF17646C);
  static const badgeTag = Color(0xFFF4DCA8);
  static const badgeTagText = Color(0xFF765018);

  static const categoryGoldSoft = Color(0xFFF6EDCF);
  static const categoryLeafSoft = Color(0xFFE4ECDA);

  // Values the CSS writes with color-mix() or an rgb() alpha. Precomputed
  // as ARGB so nothing here depends on a runtime blend.
  /// `rgb(16 47 46 / 0.65)` -- the modal scrim.
  static const overlay = Color(0xA6102F2E);

  /// `rgb(255 253 248 / 0.08)` -- hover on a dark ground.
  static const hoverOnDark = Color(0x14FFFDF8);

  /// `rgb(255 253 248 / 0.12)` -- a selected row on a dark ground.
  static const selectedOnDark = Color(0x1FFFFDF8);

  /// `rgb(248 245 232 / 0.2)` -- a rule on a dark ground.
  static const lineOnDark = Color(0x33F8F5E8);

  /// `rgb(34 117 120 / 0.28)` -- the focus ring on light.
  static const focusRing = Color(0x47227578);

  /// `rgb(225 199 122 / 0.72)` -- the focus ring on the header's green.
  static const focusRingGold = Color(0xB8E1C77A);

  /// The muted text of the header and other dark grounds.
  static const lightMuted = Color(0xFFC6D7CC);

  /// `color-mix(in srgb, gold 30%, transparent)` -- the header's underline.
  static const headerRule = Color(0x4DE1C77A);

  /// `color-mix(in srgb, gold 16%, transparent)` -- the beta pill's ground.
  static const betaPill = Color(0x29E1C77A);

  /// `color-mix(in srgb, gold 60%, transparent)` -- the beta pill's border.
  static const betaPillBorder = Color(0x99E1C77A);

  /// The learning pages' background, top to bottom. One continuous ramp for
  /// the whole page: `/analysis` says explicitly not to restart it per
  /// section, and the same holds for a scroll view.
  static const learningGradient = <Color>[
    Color(0xFFF7F4EA),
    Color(0xFFEEF1E7),
    Color(0xFFDFE9E1),
    Color(0xFFC6D8CE),
    Color(0xFFA5BEB2),
    Color(0xFF7F9F93),
  ];
  static const learningGradientStops = <double>[0, .25, .5, .68, .84, 1];

  /// The footer that sits at the end of a learning page.
  static const learningFooter = Color(0xFF688A77);
  static const learningFooterLink = Color(0xFFE1E7DD);
  static const learningFooterCopyright = Color(0xFFAFC1B6);

  /// The two controls at the foot of a question card (討論區, 問題回報).
  static const questionFootBorder = Color(0xFFB9B2A6);
  static const questionFootText = Color(0xFF625D54);
  static const questionFootHover = Color(0xFFF0ECE4);
}

/// The type scale. The CSS names are kept; the rem values are multiplied by
/// 16 to get logical pixels, which is what Flutter's `fontSize` is in.
///
/// Flutter scales text by the platform's accessibility setting on its own,
/// so these are the unscaled sizes -- the same relationship `rem` has to a
/// browser's default font size.
class SpiritText {
  const SpiritText._();

  static const micro = 11.0; // 0.6875rem
  static const caption = 12.0; // 0.75rem
  static const label = 13.0; // 0.8125rem
  static const small = 14.0; // 0.875rem
  static const subtitle = 15.0; // 0.9375rem
  static const body = 16.0; // 1rem
  static const reading = 18.0; // 1.125rem
  static const heading = 20.0; // 1.25rem
  static const section = 24.0; // 1.5rem
  static const character = 30.0; // 1.875rem
  static const title = 32.0; // 2rem
  static const displaySm = 40.0; // 2.5rem
  static const displayMd = 48.0; // 3rem
  static const displayLg = 56.0; // 3.5rem

  // Line heights, as Flutter's `height` (a multiple of font size, which is
  // what the CSS values already are).
  static const leadingTight = 1.25;
  static const leadingCompact = 1.3;
  static const leadingSnug = 1.35;
  static const leadingComfortable = 1.4;
  static const leadingNormal = 1.5;
  static const leadingRelaxed = 1.65;
  static const leadingLoose = 1.85;

  // Letter spacing. The CSS is in `em`; Flutter's is in logical pixels, so
  // each of these is multiplied by its font size at the point of use.
  // Stated as the em value to keep the name honest.
  static const trackingTightEm = -0.025;
  static const trackingSubtleEm = 0.015;
  static const trackingWideEm = 0.02;
  static const trackingDisplayEm = 0.03;
  static const trackingWiderEm = 0.06;
  static const trackingCapsEm = 0.1;

  /// Letter spacing in logical pixels for a given size.
  static double tracking(double em, double fontSize) => em * fontSize;
}

/// The four-pixel spacing grid, and the page-level intervals named in the
/// CSS. `gutter` is the only one that changes with width on a phone.
class SpiritSpace {
  const SpiritSpace._();

  static const unit = 4.0;
  static const x1 = 4.0;
  static const x2 = 8.0;
  static const x3 = 12.0;
  static const x4 = 16.0;
  static const x6 = 24.0;
  static const x8 = 32.0;
  static const x12 = 48.0;
  static const x16 = 64.0;

  /// The horizontal page inset. The web uses 16 / 40 / 70 for mobile,
  /// tablet and desktop; a phone is the first of those and a tablet in
  /// landscape the second.
  static const gutter = 16.0;
  static const gutterMd = 40.0;

  static const pageBottom = 72.0; // 4.5rem
  static const sectionSm = 48.0;
  static const sectionMd = 64.0;
  static const sectionLg = 72.0;

  /// The web's `--container-site`, 70rem. A phone never reaches it; a
  /// tablet does, and content is centred inside it there rather than
  /// stretching to the glass.
  static const containerSite = 1120.0;
}

/// The radius scale. Semantic names, because the CSS ones are: a card and a
/// panel differ, and the generic `rounded-lg` aliases exist only so the
/// Tailwind utilities land on the same ladder.
class SpiritRadius {
  const SpiritRadius._();

  static const small = 8.0;
  static const image = 10.0;
  static const control = 12.0;
  static const surface = 16.0;
  static const card = 20.0;
  static const panel = 28.0;

  /// A pill. The CSS writes `999px`.
  static const pill = 999.0;
}

/// The shadow ladder. Colour and geometry both, because the CSS states both
/// and a shadow with the default black reads cold against the cream -- which
/// AGENTS.md's visual direction explicitly rules out.
class SpiritShadow {
  const SpiritShadow._();

  static const _tint = Color(0xFF173F3A);

  static List<BoxShadow> get subtle => [
    BoxShadow(
      color: _tint.withValues(alpha: 0.05),
      blurRadius: 8,
      offset: const Offset(0, 2),
    ),
  ];

  static List<BoxShadow> get card => [
    BoxShadow(
      color: _tint.withValues(alpha: 0.06),
      blurRadius: 28,
      offset: const Offset(0, 8),
    ),
  ];

  static List<BoxShadow> get raised => [
    BoxShadow(
      color: _tint.withValues(alpha: 0.09),
      blurRadius: 34,
      offset: const Offset(0, 12),
    ),
  ];

  static List<BoxShadow> get float => [
    BoxShadow(
      color: _tint.withValues(alpha: 0.15),
      blurRadius: 64,
      offset: const Offset(0, 20),
    ),
  ];
}

/// Control heights and icon sizes, so a button and the glyph in it are
/// sized from the same ladder as on the web.
class SpiritSizes {
  const SpiritSizes._();

  static const controlSm = 32.0;
  static const controlNav = 36.0;
  static const controlMd = 42.0;
  static const controlLg = 48.0;

  static const iconXs = 12.0;
  static const iconSm = 16.0;
  static const iconMd = 20.0;
  static const iconLg = 24.0;
  static const iconXl = 32.0;

  /// The header, which is 80 / 70 / 62 on the web for desktop, tablet and
  /// mobile. A phone gets the last.
  static const headerHeight = 62.0;
  static const headerHeightTablet = 70.0;

  /// The minimum tappable square. Not a web token: the web's hover targets
  /// may be smaller than a finger, and these screens are all finger.
  static const minTouch = 48.0;
}

/// Motion. The durations and curves are the CSS ones; honouring
/// `prefers-reduced-motion` is [reducedMotion], which reads the platform
/// setting the same way the web query does.
class SpiritMotion {
  const SpiritMotion._();

  static const fast = Duration(milliseconds: 120);
  static const standard = Duration(milliseconds: 180);
  static const slow = Duration(milliseconds: 250);
  static const progress = Duration(milliseconds: 350);

  static const easeStandard = Cubic(0.2, 0, 0, 1);
  static const easeEmphasized = Cubic(0.2, 0.8, 0.2, 1);

  /// Whether the user asked for less movement.
  ///
  /// The web checks `prefers-reduced-motion`; this is the same setting as
  /// the platform reports it. Every optional movement in this app is behind
  /// it, which is a requirement in AGENTS.md rather than a nicety.
  static bool reducedMotion(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}

/// The web's breakpoints, for the two places a phone app still needs them:
/// a tablet in landscape, and a foldable.
class Breakpoints {
  const Breakpoints._();

  static const sm = 640.0; // 40rem
  static const md = 768.0; // 48rem
  static const lg = 1024.0; // 64rem

  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).width < sm;
  static bool isMedium(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= md;

  /// The horizontal page inset for the current width.
  static double gutter(BuildContext context) =>
      isMedium(context) ? SpiritSpace.gutterMd : SpiritSpace.gutter;
}
