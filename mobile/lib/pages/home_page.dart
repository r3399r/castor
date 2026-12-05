import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/generated/models.dart';
import '../auth/auth_controller.dart';
import '../core/number_format.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/remote_svg.dart';
import '../widgets/ui.dart';

/// The landing page: `webapp/app/page.tsx` and its six sections, in order --
/// hero, stats bar, popular subjects, the analysis feature, the four
/// highlights, and the closing call to action.
///
/// Everything a visitor sees here is readable without an account, which is
/// the point of the page: the two links at the foot go to the only screens
/// a signed-out visitor can use (the plan list, whose prices come from the
/// public `GET /api/info/plans`, and the donation record, which is evidence
/// and would be worthless behind a sign-in).
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  GetApiInfoStatsResponse? _stats;
  List<PopularSubject>? _popular;

  /// Each section drops itself on failure rather than showing an error.
  ///
  /// This is the web's behaviour and it is the right one here: the landing
  /// page is the first thing a visitor sees, and a row of empty cells or a
  /// red box says less about the product than the section simply not being
  /// there. Nothing on this page is load-bearing.
  bool _statsFailed = false;
  bool _popularFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AuthController>().api;
    // Two independent requests, both unauthenticated. Started together --
    // the stats bar and the subject cards do not depend on each other, and
    // a phone's latency is the thing worth saving here.
    await Future.wait([
      api
          .getApiInfoStats()
          .then((stats) {
            if (mounted) setState(() => _stats = stats);
          })
          .catchError((Object _) {
            if (mounted) setState(() => _statsFailed = true);
          }),
      api
          .getApiInfoPopular()
          .then((popular) {
            if (mounted) setState(() => _popular = popular);
          })
          .catchError((Object _) {
            if (mounted) setState(() => _popularFailed = true);
          }),
    ]);
  }

  @override
  Widget build(BuildContext context) => AppShell(
    background: PageBackground.cream,
    onRefresh: _load,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Hero(),
        if (!_statsFailed) _StatsBar(stats: _stats),
        if (!_popularFailed) _PopularSubjects(subjects: _popular),
        const _FeatureSection(),
        const _Highlights(),
        const _CallToAction(),
      ],
    ),
  );
}

/// `HomeHero`.
///
/// The headline is a promise about the learner's progress, not an
/// instruction to them -- imperative phrasing ("practise what you should
/// practise") reads as scolding in Chinese.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) => PageBody(
    vertical: SpiritSpace.x8,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x4,
      children: [
        // The hero's motion graphic is a GSAP timeline on the web
        // (`HomeHeroMotion`). Not ported: it is a decorative animation
        // whose only purpose is to fill the second half of a two-column
        // desktop layout that does not exist on a phone, and AGENTS.md
        // asks for decoration to stay subtle. The eyebrow, headline and
        // the three pillars are the content.
        Text(
          '學益 - Learn for Good',
          style: TextStyle(
            fontSize: SpiritText.small,
            fontWeight: FontWeight.w700,
            color: SpiritColors.leaf,
            letterSpacing: SpiritText.tracking(0.12, SpiritText.small),
          ),
        ),
        const Text(
          '找到適合自己的學習節奏，\n也讓努力帶來更多好事',
          style: TextStyle(
            fontSize: SpiritText.character,
            fontWeight: FontWeight.w700,
            height: SpiritText.leadingTight,
            color: SpiritColors.canopy,
          ),
        ),
        const Text(
          '涵蓋高中、大學、公職及證照考試，依照你的作答表現，動態調整練習內容，'
          '掌握學習重點、追蹤成長。讓每一次努力不只累積知識，也有機會成為支持公益的力量。',
          style: TextStyle(
            fontSize: SpiritText.body,
            height: SpiritText.leadingRelaxed,
            color: SpiritColors.muted,
          ),
        ),
        // The three pillars, named once in a form that can be read at a
        // glance. The prose above carries the promise; this carries the
        // vocabulary the rest of the page uses for the same three
        // things.
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: SpiritSpace.x4,
            vertical: SpiritSpace.x4,
          ),
          decoration: const BoxDecoration(
            color: SpiritColors.mist,
            borderRadius: BorderRadius.all(
              Radius.circular(SpiritRadius.surface),
            ),
            border: Border(
              left: BorderSide(color: SpiritColors.leaf, width: 4),
            ),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x1,
            children: [
              Text(
                '越練越懂你，學習更有方向。',
                style: TextStyle(
                  fontSize: SpiritText.body,
                  fontWeight: FontWeight.w700,
                  color: SpiritColors.canopy,
                ),
              ),
              Text(
                '個人化練習 × 學習分析 × 公益培育',
                style: TextStyle(
                  fontSize: SpiritText.small,
                  color: SpiritColors.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// `HomeStatsBar`.
///
/// The labels are the fixed part of the bar; only the numbers come from the
/// API. Keeping them here rather than deriving the rows from the response
/// means the cells exist from the first paint instead of appearing once the
/// fetch lands.
class _StatsBar extends StatelessWidget {
  const _StatsBar({required this.stats});

  final GetApiInfoStatsResponse? stats;

  /// Below this many registered users the count says more about how new the
  /// site is than about what it offers, so that one cell is dropped instead
  /// of shown small.
  static const _minUserCount = 100;

  @override
  Widget build(BuildContext context) {
    final cells = <(String, int?)>[
      ('種類別', stats?.categoryCount),
      ('種科目', stats?.subjectCount),
      ('張試卷', stats?.examCount),
      ('道試題', stats?.questionCount),
      // The user cell stays out while the count is unknown as well as when
      // it is too low: four cells that gain a fifth is a better first paint
      // than five that lose one, and the low case is the one that actually
      // happens for now.
      if (stats != null && stats!.userCount >= _minUserCount)
        ('名使用者', stats!.userCount),
    ];

    return Container(
      decoration: const BoxDecoration(
        border: Border.symmetric(
          horizontal: BorderSide(color: SpiritColors.line),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: SpiritSpace.x8),
      child: Column(
        children: [
          for (final (label, value) in cells)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: SpiritSpace.x4),
              child: Column(
                spacing: SpiritSpace.x2,
                children: [
                  // The web rolls these on a reel (`SlotNumber`). Not
                  // ported: it animates once on first intersection, which
                  // on a phone is a flourish nobody is positioned to see,
                  // and it would have to be suppressed under reduced
                  // motion anyway. A reserved box keeps the bar from
                  // jumping when the fetch lands, which is the part that
                  // mattered.
                  SizedBox(
                    height: 44,
                    child: value == null
                        ? null
                        : Center(
                            child: Text(
                              formatNumber(value),
                              style: const TextStyle(
                                fontSize: SpiritText.title,
                                fontWeight: FontWeight.w700,
                                color: SpiritColors.canopy,
                              ),
                            ),
                          ),
                  ),
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// `HomeCategories`: the popular subjects and the exams filed under them.
///
/// Dropped entirely when the list comes back empty, which the web does too:
/// an empty response means the catalogue has no servable questions yet,
/// which is a true thing about the site and not an error to paper over. It
/// also beats the invented subject names that used to stand here.
class _PopularSubjects extends StatelessWidget {
  const _PopularSubjects({required this.subjects});

  final List<PopularSubject>? subjects;

  static const _cardColors = [
    SpiritColors.paper,
    SpiritColors.categoryGoldSoft,
    SpiritColors.categoryLeafSoft,
  ];

  @override
  Widget build(BuildContext context) {
    if (subjects != null && subjects!.isEmpty) return const SizedBox.shrink();

    return PageBody(
      vertical: SpiritSpace.x8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x6,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x2,
            children: [
              Text(
                '熱門分類',
                style: TextStyle(
                  fontSize: SpiritText.small,
                  fontWeight: FontWeight.w700,
                  color: SpiritColors.leaf,
                  letterSpacing: SpiritText.tracking(0.12, SpiritText.small),
                ),
              ),
              const Text(
                '熱門考試 / 科目',
                style: TextStyle(
                  fontSize: SpiritText.section,
                  fontWeight: FontWeight.w700,
                  color: SpiritColors.canopy,
                ),
              ),
            ],
          ),
          if (subjects == null)
            // Mirrors a real card line for line, so the page does not grow
            // when the fetch lands.
            for (var i = 0; i < 3; i++)
              _SubjectCard(color: _cardColors[i], subject: null)
          else
            for (var i = 0; i < subjects!.length; i++)
              _SubjectCard(
                color: _cardColors[i % _cardColors.length],
                subject: subjects![i],
              ),
        ],
      ),
    );
  }
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({required this.color, required this.subject});

  final Color color;
  final PopularSubject? subject;

  /// What `GET /api/info/popular` returns at most, so the placeholder
  /// reserves the space the real card will take.
  static const _rowsPerCard = 5;

  @override
  Widget build(BuildContext context) {
    final exams = subject?.exams;
    return Container(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(SpiritRadius.card),
        border: Border.all(color: SpiritColors.leaf, width: 2),
        boxShadow: SpiritShadow.card,
      ),
      padding: const EdgeInsets.all(SpiritSpace.x3),
      child: Container(
        padding: const EdgeInsets.all(SpiritSpace.x4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SpiritRadius.control),
          border: Border.all(color: SpiritColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            subject == null
                ? const _Bar(width: 96, fontSize: SpiritText.character)
                : Text(
                    subject!.name,
                    style: const TextStyle(
                      fontSize: SpiritText.character,
                      fontWeight: FontWeight.w700,
                      color: SpiritColors.canopy,
                    ),
                  ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: SpiritSpace.x4),
              child: Divider(),
            ),
            if (subject == null)
              for (var i = 0; i < _rowsPerCard; i++)
                const _ExamRow(
                  child: _Bar(width: 128, fontSize: SpiritText.body),
                )
            else if (exams!.isEmpty)
              // A popular subject whose questions are filed under no exam.
              // Saying so is better than an empty card, and better than
              // dropping a subject people are answering.
              const _ExamRow(
                child: Text(
                  '尚未分類試卷',
                  style: TextStyle(
                    fontSize: SpiritText.body,
                    color: SpiritColors.muted,
                  ),
                ),
              )
            else
              for (final exam in exams)
                _ExamRow(
                  child: Text(
                    exam.name,
                    style: const TextStyle(
                      fontSize: SpiritText.body,
                      color: SpiritColors.ink,
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _ExamRow extends StatelessWidget {
  const _ExamRow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(
      horizontal: SpiritSpace.x1,
      vertical: SpiritSpace.x2,
    ),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: SpiritColors.line)),
    ),
    child: child,
  );
}

/// A grey bar standing in for a line of text that has not arrived.
///
/// Sized from the line box of the text it replaces rather than in raw
/// pixels, which is the mistake the web's version records: a bar sized in
/// pixels came out a few short per line and the card grid visibly grew as
/// the fetch landed.
class _Bar extends StatelessWidget {
  const _Bar({required this.width, required this.fontSize});

  final double width;
  final double fontSize;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: fontSize * SpiritText.leadingNormal,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          width: width,
          height: 20,
          decoration: BoxDecoration(
            color: SpiritColors.mist,
            borderRadius: BorderRadius.circular(SpiritRadius.pill),
          ),
        ),
      ),
    ),
  );
}

/// `HomeFeature`: the analysis illustration and the three things it shows.
class _FeatureSection extends StatelessWidget {
  const _FeatureSection();

  static const _features = <(String, String, String)>[
    ('/bulb.svg', '觀念分類分析', '依據題目觀念分類整理，建立系統化學習架構'),
    ('/proficiency.svg', '熟悉度等級', '以 1-10 等級呈現掌握度，清楚辨識強弱分布'),
    ('/practice.svg', '智慧練習串聯', '自動補強弱項觀念，提升學習效率'),
  ];

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: SpiritColors.mist,
    child: PageBody(
      vertical: SpiritSpace.x12,
      child: Column(
        spacing: SpiritSpace.x8,
        children: [
          const Column(
            spacing: SpiritSpace.x4,
            children: [
              Text(
                '掌握每個觀念的學習狀態',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: SpiritText.section,
                  fontWeight: FontWeight.w700,
                  height: SpiritText.leadingTight,
                  color: SpiritColors.canopy,
                ),
              ),
              Text(
                '每次作答後，系統都會自動分析，為你找出需要加強的觀念。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: SpiritText.body,
                  height: SpiritText.leadingRelaxed,
                  color: SpiritColors.muted,
                ),
              ),
            ],
          ),
          const RemoteImage(
            path: '/pic-charts.webp',
            semanticLabel: '觀念熟悉度分析示意圖',
            maxWidth: 480,
          ),
          Column(
            children: [
              for (final (icon, title, description) in _features)
                _FeatureRow(icon: icon, title: title, description: description),
            ],
          ),
        ],
      ),
    ),
  );
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.description,
  });

  final String icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: SpiritSpace.x6),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: SpiritColors.line)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x4,
      children: [
        RemoteSvg(path: icon, size: 48),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x1,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: SpiritText.heading,
                  fontWeight: FontWeight.w700,
                  color: SpiritColors.canopy,
                ),
              ),
              Text(
                description,
                style: const TextStyle(
                  fontSize: SpiritText.body,
                  height: SpiritText.leadingRelaxed,
                  color: SpiritColors.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// `HomeHighlights`: the four things the product is, in the web's order.
class _Highlights extends StatelessWidget {
  const _Highlights();

  static const _highlights = <(String, String, String)>[
    ('/book.svg', '精選題庫', '涵蓋歷屆試題與高頻考點，並持續更新與優化內容，確保題庫品質與時效性，讓你能更精準掌握考試方向。'),
    ('/devices.svg', '支援多平台', '支援網頁與行動裝置，無論使用電腦、平板或手機，都能隨時接續學習進度，靈活安排練習時間。'),
    ('/ai.svg', '智慧練習', '依據你的作答表現，自動調整題目難度與出題方向，提供個人化練習建議，幫助你逐步強化弱點，提升整體學習效率。'),
    ('/socialnetwork.svg', '社群解析', '與其他考友在社群討論不會的題目、分享解題思路、交換學習資源，備考的路上不孤單。'),
  ];

  @override
  Widget build(BuildContext context) => PageBody(
    vertical: SpiritSpace.x12,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x8,
      children: [
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x4,
          children: [
            Text(
              '讓學習\n更有效率',
              style: TextStyle(
                fontSize: SpiritText.section,
                fontWeight: FontWeight.w700,
                height: SpiritText.leadingTight,
                color: SpiritColors.canopy,
              ),
            ),
            Text(
              '從題庫練習到作答分析，完整掌握你的學習進度，短時間內有感提升成績。',
              style: TextStyle(
                fontSize: SpiritText.body,
                height: SpiritText.leadingRelaxed,
                color: SpiritColors.muted,
              ),
            ),
          ],
        ),
        // One column rather than the web's 2x2: at this width two
        // columns of this much Chinese prose would be four or five
        // characters wide.
        Column(
          spacing: SpiritSpace.x6,
          children: [
            for (final (icon, title, description) in _highlights)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: SpiritSpace.x3,
                children: [
                  RemoteSvg(path: icon),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: SpiritSpace.x1,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: SpiritText.reading,
                            fontWeight: FontWeight.w700,
                            color: SpiritColors.canopy,
                          ),
                        ),
                        Text(
                          description,
                          style: const TextStyle(
                            fontSize: SpiritText.small,
                            height: SpiritText.leadingRelaxed,
                            color: SpiritColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    ),
  );
}

/// `HomeCTA`.
///
/// The buttons are hand-dressed rather than [SpiritButton]s, for the reason
/// the web states: this band is `--color-spirit-forest` and the primary
/// button paints `--color-spirit-canopy`, two dark greens one step apart,
/// which would leave the button nearly invisible against the band.
class _CallToAction extends StatelessWidget {
  const _CallToAction();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: SpiritColors.forest,
    child: PageBody(
      vertical: SpiritSpace.x12,
      child: Column(
        spacing: SpiritSpace.x4,
        children: [
          const Text(
            '準備好開始了嗎？',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: SpiritText.section,
              fontWeight: FontWeight.w700,
              height: SpiritText.leadingTight,
              color: SpiritColors.onDark,
            ),
          ),
          Text(
            '現在就加入，從第一題開始累積你的學習優勢，也累積一份公益。',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: SpiritText.body,
              height: SpiritText.leadingRelaxed,
              color: SpiritColors.onDark.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: SpiritSpace.x2),
          // Stacked and full width, which is what the web's narrow
          // breakpoint does: two Chinese labels of this length overflow
          // one row on a phone.
          _CtaButton(
            label: '查看訂閱方案',
            filled: true,
            onTap: () => context.go(Routes.subscription),
          ),
          _CtaButton(
            label: '公益捐款紀錄',
            filled: false,
            onTap: () => context.go(Routes.impact),
          ),
        ],
      ),
    ),
  );
}

class _CtaButton extends StatelessWidget {
  const _CtaButton({
    required this.label,
    required this.filled,
    required this.onTap,
  });

  final String label;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: filled ? SpiritColors.cream : Colors.transparent,
    borderRadius: BorderRadius.circular(SpiritRadius.control),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(SpiritRadius.control),
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: SpiritSizes.controlLg),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SpiritRadius.control),
          border: filled
              ? null
              : Border.all(color: SpiritColors.onDark.withValues(alpha: 0.4)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: SpiritText.body,
            fontWeight: FontWeight.w700,
            color: filled ? SpiritColors.canopy : SpiritColors.onDark,
          ),
        ),
      ),
    ),
  );
}
