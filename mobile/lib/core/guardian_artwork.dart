/// Presentation-only catalog. Keys do not replace backend species
/// identifiers.
///
/// Ported from `webapp/lib/guardianArtwork.ts`, and it is the **second** copy
/// of this catalogue rather than a replacement for the first: the webapp
/// keeps its own, because its artwork is its own `public/` directory. Both
/// read the same eight `guardian.code` values out of the database, so a code
/// renamed in one has to be renamed in the other, and GUARDIAN.md's list of
/// the places an egg's identity lives is one entry longer than it was.
///
/// What a mismatch looks like, which is the reason this file is documented
/// rather than terse: [artworkFor] answers null, the widget falls back to
/// the shared locked egg, nothing logs and nothing fails to build. The only
/// symptom is artwork that never appears. `/admin/species` on the web is the
/// fastest check and works in any environment.
///
/// The spirit's name stays here and not in the database -- a question asked
/// and settled on the web side on 2026-11-21. It names the animal drawn, so
/// it is bound to the artwork files, and those only ship by deploy. In the
/// database the same change would be a deploy plus a SQL run kept in step,
/// and forgetting the SQL would print 海豚精靈 over a picture of a penguin
/// with nothing failing. [stages] and [tone] are the same kind of data for
/// the same reason.
///
/// There is no `category` field. It named the cause a species supported,
/// which is the database's to say (`guardian.category_id`) and was a fourth
/// copy of `charity_category.name` in the frontend. The screens read the
/// label their caller already has from the API.
library;

/// Which scene background a species is drawn against. `forest` is the base;
/// only `sky` overrides it.
enum SpiritTone { forest, sky }

class SpiritDefinition {
  const SpiritDefinition({
    required this.name,
    required this.tone,
    required this.stages,
    this.artwork,
  });

  /// The spirit's name, e.g. 貓精靈 -- the animal drawn.
  ///
  /// Not `guardian.name`, which is the egg's (暖陽之蛋): you buy an egg and
  /// raise a spirit, and both names are rendered, in their own places. None
  /// of the eight egg names mentions an animal, which is the whole
  /// difference between them.
  final String name;

  /// The directory the five images live in, under the webapp's public root.
  /// Absent until the five files ship, which [artworkFor] checks.
  final String? artwork;

  final SpiritTone tone;

  /// One label per level, indexed by it, so exactly five.
  final List<String> stages;
}

const _defaultStages = ['初生', '萌芽', '探索', '茁壯', '綻放'];

const spiritCatalog = <String, SpiritDefinition>{
  'cat': SpiritDefinition(
    name: '貓精靈',
    artwork: '/illustrations/guardians/cat',
    tone: SpiritTone.forest,
    stages: _defaultStages,
  ),
  'otter': SpiritDefinition(
    name: '水獺精靈',
    artwork: '/illustrations/guardians/otter',
    tone: SpiritTone.sky,
    stages: _defaultStages,
  ),
  'dog': SpiritDefinition(
    name: '狗精靈',
    artwork: '/illustrations/guardians/dog',
    tone: SpiritTone.forest,
    stages: _defaultStages,
  ),
  'rabbit': SpiritDefinition(
    name: '兔子精靈',
    artwork: '/illustrations/guardians/rabbit',
    tone: SpiritTone.forest,
    stages: _defaultStages,
  ),
  'penguin': SpiritDefinition(
    name: '企鵝精靈',
    artwork: '/illustrations/guardians/penguin',
    tone: SpiritTone.sky,
    stages: ['初生', '萌芽', '探索', '壯大', '綻放'],
  ),
  'bird': SpiritDefinition(
    name: '彩羽鳥靈',
    artwork: '/illustrations/guardians/bird',
    tone: SpiritTone.sky,
    stages: ['初生', '萌芽', '探索', '展翼', '綻放'],
  ),
  'deer': SpiritDefinition(
    name: '森林鹿靈',
    artwork: '/illustrations/guardians/deer',
    tone: SpiritTone.forest,
    stages: _defaultStages,
  ),
  'fennec': SpiritDefinition(
    name: '星冠狐靈',
    artwork: '/illustrations/guardians/fennec',
    tone: SpiritTone.forest,
    stages: ['初生', '萌芽', '探索', '壯大', '綻放'],
  ),
};

/// The highest level a guardian reaches, and the number of stages the growth
/// track draws.
///
/// `LEVEL_XP_THRESHOLDS` in `backend_new/src/lib/guardianLevel.ts` has four
/// entries, so five levels. The thresholds themselves are **not** copied
/// here: the only screen that needs them reads `nextLevelXp` off
/// `GET /api/guardian`, which the server computes. The count is here because
/// the track has to draw five cells before any guardian exists.
const int kMaxGuardianLevel = 5;

/// The drawn spirit a `guardian.code` depicts, or null when none is drawn --
/// a normal state, and every caller falls back to the locked egg.
///
/// Checks `artwork`, not just membership, so a catalog entry added before
/// its files ship cannot claim artwork that [spiritImagePath] would then
/// return null for.
SpiritDefinition? artworkFor(String code) {
  final species = spiritCatalog[code];
  return species?.artwork == null ? null : species;
}

/// The public path of one level's image, or null when the species has none.
String? spiritImagePath(String code, int level) {
  final root = spiritCatalog[code]?.artwork;
  if (root == null) return null;
  final clamped = level.clamp(1, kMaxGuardianLevel);
  return '$root/lv$clamped.webp';
}

/// The shared locked egg, shown for a level not yet reached and for a code
/// with no artwork.
///
/// Locked eggs must never reveal future character artwork -- a requirement
/// in AGENTS.md, and the reason this is one constant rather than a per
/// species placeholder.
const String kLockedEggPath = '/images/locked-egg.webp';

/// The decorative images the box screen's hero and plaque use.
const String kSpiritGardenHeroPath = '/images/spirit-garden-hero.webp';
const String kPointsVineTopLeftPath = '/images/points-vine-top-left.webp';
const String kPointsVineBottomRightPath =
    '/images/points-vine-bottom-right.webp';
const String kSpiritGardenLeavesPath =
    '/images/spirit-garden-mobile-leaves.webp';

/// The label 「任一公益類別」 for an egg whose `category` comes back null.
///
/// The VIP egg is the only such row today, and its null category is what
/// lets its owner direct a real donation to any category. Deciding on the
/// response's own null rather than on the code means a second
/// category-less egg needs no change here.
const String kAnyCategoryLabel = '任一公益類別';
