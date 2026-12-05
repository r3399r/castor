import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/generated/models.dart';
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../core/beta.dart';
import '../core/growth_stage.dart';
import '../core/guardian_artwork.dart';
import '../core/invest.dart';
import '../core/number_format.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/spirit_art.dart';
import '../widgets/ui.dart';
import 'donation_page.dart' show DonationEntry;

/// 精靈養成 -- `webapp/app/box/BoxClient.tsx` and `SupportNote.tsx`.
///
/// Three tabs: the guardian being raised, the egg shop, and the collection.
///
/// **Nothing here decides what is for sale.** `GET /store/species` reports
/// `betaLocked` and `requiresSubscription` per egg and each card reads its
/// own: `BETA_MODE` in the API Lambda and this build's own `BETA_MODE` are
/// set in different places, so a shelf deciding for itself could offer an
/// egg that `POST /store/redeem` then refuses.
///
/// **No XP rate is written here either.** It comes from
/// `GET /api/info/growth`, so that what this screen states before an
/// investment and what the server grants after it cannot drift apart.
class BoxPage extends StatefulWidget {
  const BoxPage({super.key});

  @override
  State<BoxPage> createState() => _BoxPageState();
}

enum _Tab { growing, store, collection }

class _BoxPageState extends State<BoxPage> {
  _Tab _tab = _Tab.growing;

  List<Guardian> _guardians = const [];
  List<GuardianSpecies> _species = const [];
  int _totalPoints = 0;

  /// The published growth-bonus rate, or null until the server answers.
  ///
  /// Shared with the subscription screen, which advertises the same rate --
  /// one endpoint rather than a constant each side could disagree about.
  /// null means 「not known yet」, which is not 「no bonus」;
  /// [effectiveBonusPercent] is what collapses the two into the one state
  /// this screen can render.
  ///
  /// A failure to read it is deliberately not surfaced: this screen is
  /// correct without the rate -- no bonus is stated and the slider caps at
  /// the raw XP gap -- so a failed rate must not become an error that hides
  /// the spirits. The subscription screen, whose whole subject is the
  /// benefit, does report it.
  int? _publishedBonusPercent;

  bool _loading = true;
  String? _loadError;
  String? _actionError;
  bool _refreshFailed = false;
  bool _busy = false;

  int? _selectedGuardianId;
  int _pointsToUse = 1;

  @override
  void initState() {
    super.initState();
    _reload()
        .catchError((Object _) {
          if (mounted) setState(() => _loadError = '無法載入精靈資料，請稍後再試。');
        })
        .whenComplete(() {
          if (mounted) setState(() => _loading = false);
        });
    _loadBonus();
  }

  /// Both endpoints report `totalPoints`, and both are invalidated by either
  /// action -- redeeming changes the shop and the balance, investing changes
  /// the guardian and the balance -- so they are always refreshed together.
  Future<void> _reload() async {
    final api = context.read<AuthController>().api;
    final results = await Future.wait([
      api.getApiGuardian(),
      api.getApiStoreSpecies(),
    ]);
    if (!mounted) return;
    final guardianRes = results[0] as GetApiGuardianResponse;
    final storeRes = results[1] as GetApiStoreSpeciesResponse;
    setState(() {
      _guardians = guardianRes.data;
      _species = storeRes.data;
      _totalPoints = guardianRes.totalPoints;
      _pointsToUse = _pointsToUse.clamp(
        1,
        guardianRes.totalPoints.clamp(1, 1 << 31),
      );
    });
    // The header's balance comes from the controller, so it has to move
    // too: the two numbers sit a finger's width apart on this screen.
    await context.read<AuthController>().refreshMe();
  }

  Future<void> _loadBonus() async {
    final api = context.read<AuthController>().api;
    try {
      final growth = await api.getApiInfoGrowth();
      if (mounted) {
        setState(
          () => _publishedBonusPercent = growth.subscriberXpBonusPercent,
        );
      }
    } catch (_) {
      // See the field's doc: no rate is a state this screen renders.
    }
  }

  /// Refreshes the view after an action that already succeeded.
  ///
  /// Deliberately outside the action's own error handling. A failure here
  /// means the figures on screen are stale, **not** that the action failed
  /// -- reporting it as a failure would invite a retry, and a retried
  /// redeem answers `ALREADY_OWNED` while a retried invest spends the
  /// points a second time.
  void _refreshAfterAction() {
    setState(() => _refreshFailed = false);
    _reload().catchError((Object _) {
      if (mounted) setState(() => _refreshFailed = true);
    });
  }

  Guardian? get _guardian {
    if (_guardians.isEmpty) return null;
    for (final guardian in _guardians) {
      if (guardian.id == _selectedGuardianId) return guardian;
    }
    return _guardians.first;
  }

  @override
  Widget build(BuildContext context) => AppShell(
    onRefresh: _reload,
    child: AuthGuard(child: PageBody(child: _body(context))),
  );

  Widget _body(BuildContext context) {
    if (_loading) return const LoadingState();
    if (_loadError != null) {
      return ErrorStateView(message: _loadError!, onRetry: () => _reload());
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x6,
      children: [
        _Hero(points: _totalPoints),
        SpiritTabs<_Tab>(
          label: '精靈養成功能',
          value: _tab,
          onChanged: (tab) => setState(() => _tab = tab),
          items: const [
            (value: _Tab.growing, label: '培育中', icon: Icons.grass),
            (value: _Tab.store, label: '精靈商店', icon: Icons.storefront),
            (value: _Tab.collection, label: '我的圖鑑', icon: Icons.menu_book),
          ],
        ),
        if (_refreshFailed)
          const NoticeBox(
            tone: NoticeTone.warning,
            child: Text(
              '操作已完成，但畫面上的數字可能不是最新的。請下拉重新整理。',
              style: TextStyle(
                fontSize: SpiritText.small,
                color: SpiritColors.goldInk,
              ),
            ),
          ),
        switch (_tab) {
          _Tab.growing => _growing(context),
          _Tab.store => _store(context),
          _Tab.collection => _collection(context),
        },
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 培育中
  // -------------------------------------------------------------------------

  Widget _growing(BuildContext context) {
    final guardian = _guardian;
    if (guardian == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x4,
        children: [
          SpiritPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x4,
              children: [
                const SpiritImage(code: '', level: 1, locked: true, size: 140),
                Text(
                  '還沒有正在培育的精靈',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  '完成題目累積積分，兌換第一顆蛋，開始培育你的精靈。',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    height: SpiritText.leadingRelaxed,
                  ),
                ),
                SpiritButton(
                  label: '前往練習',
                  onPressed: () => context.go(Routes.adaptive),
                ),
                SpiritButton(
                  label: '看看精靈商店',
                  variant: SpiritButtonVariant.secondary,
                  onPressed: () => setState(() => _tab = _Tab.store),
                ),
              ],
            ),
          ),
          const _HowItWorks(),
          const _SupportNote(),
        ],
      );
    }

    final definition = artworkFor(guardian.code);
    final complete = guardian.level >= kMaxGuardianLevel;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        SpiritScene(
          code: guardian.code,
          level: guardian.level,
          caption: 'LV${guardian.level}',
        ),
        SpiritPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x4,
            children: [
              Text(
                // `category == null` is not a missing value -- it means the
                // owner picks at LV5 -- so this is that state's label, not
                // a fallback for one.
                guardian.category?.name ?? kAnyCategoryLabel,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: SpiritColors.leaf,
                  letterSpacing: 1.2,
                ),
              ),
              Text(
                // The egg's name, not the spirit's: you buy an egg and
                // raise a spirit, and both names are rendered, each in its
                // own place.
                guardian.name,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              if (definition != null)
                Text(
                  '${definition.name} · '
                  '${definition.stages[(guardian.level - 1).clamp(0, definition.stages.length - 1)]}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              SpiritProgress(
                value: complete ? 1 : guardian.xp,
                max: complete ? 1 : (guardian.nextLevelXp ?? 1),
                label: '成長經驗',
              ),
              Text(
                complete
                    ? '五個成長階段已完成。'
                    : 'XP ${formatNumber(guardian.xp)}'
                          '${guardian.nextLevelXp == null ? '' : ' / ${formatNumber(guardian.nextLevelXp!)}'}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              if (_guardians.length > 1) _guardianSelector(context),
              if (complete)
                DonationEntry(guardian: guardian)
              else
                _investControls(context, guardian),
            ],
          ),
        ),
        if (definition != null)
          SpiritPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x4,
              children: [
                const SectionHeading(title: '成長進度'),
                _GrowthTrack(
                  code: guardian.code,
                  unlockedLevel: guardian.level,
                  xp: guardian.xp,
                  nextLevelXp: complete ? null : guardian.nextLevelXp,
                ),
              ],
            ),
          ),
        const _SupportNote(),
      ],
    );
  }

  Widget _guardianSelector(BuildContext context) => InputDecorator(
    decoration: const InputDecoration(labelText: '切換精靈'),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<int>(
        isExpanded: true,
        value: _guardian?.id,
        items: [
          for (final item in _guardians)
            DropdownMenuItem(
              value: item.id,
              child: Text(
                '${artworkFor(item.code)?.name ?? item.name} · LV${item.level}',
              ),
            ),
        ],
        onChanged: (id) => setState(() => _selectedGuardianId = id),
      ),
    ),
  );

  /// The invest panel: the slider, the stage's cap, and the bonus sentence.
  Widget _investControls(BuildContext context, Guardian guardian) {
    // `entitled`, not `active`: cancelling auto-renew flips the period to
    // `cancelled` immediately while the days already paid for keep running,
    // so `active` goes false for someone who still has paid access -- and
    // the server grants them the bonus regardless of what this says.
    final bonusAccess = resolveEntitlement(
      context.watch<AuthController>().entitlementInput,
    );
    final bonusPercent = effectiveBonusPercent(
      bonusAccess == true,
      _publishedBonusPercent,
    );

    final xpGap = guardian.nextLevelXp == null
        ? 0
        : (guardian.nextLevelXp! - guardian.xp).clamp(0, 1 << 31);
    // Points, not XP: the growth bonus means these differ for a subscriber.
    // This is both the cap and the figure shown as what the stage still
    // needs, so it has to be what the user would actually spend -- 2,273
    // points for a 2,500 XP gap, not 2,500.
    final pointsUntilNextLevel = pointsForXp(xpGap, bonusPercent);
    final maxInvestable = _totalPoints < pointsUntilNextLevel
        ? _totalPoints
        : pointsUntilNextLevel;
    final points = maxInvestable == 0
        ? 0
        : _pointsToUse.clamp(1, maxInvestable);
    final totalXp = investmentXp(points, bonusPercent);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x3,
      children: [
        const SectionHeading(title: '投入積分', icon: Icons.auto_awesome),
        Text(
          '選擇要投入的積分，增加這隻精靈的成長經驗。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        // On `bonusPercent`, not on entitlement: until the rate arrives
        // there is no honest number to put in this sentence, and stating
        // one this client made up is exactly what moving the rate to the
        // server was for. It renders a moment later instead.
        if (bonusPercent > 0)
          NoticeBox(
            tone: NoticeTone.warning,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpiritSpace.x1,
              children: [
                const SpiritBadge('訂閱會員', tone: SpiritBadgeTone.growth),
                Text(
                  '培育經驗額外 +$bonusPercent%',
                  style: const TextStyle(
                    fontSize: SpiritText.small,
                    fontWeight: FontWeight.w700,
                    color: SpiritColors.goldInk,
                  ),
                ),
                Text(
                  '會員加成試算：投入 ${formatNumber(points)} 點，'
                  '預計獲得 ${formatNumber(totalXp)} XP'
                  '（含 +${formatNumber(totalXp - points)} XP）',
                  style: const TextStyle(
                    fontSize: SpiritText.caption,
                    height: SpiritText.leadingRelaxed,
                    color: SpiritColors.goldInk,
                  ),
                ),
              ],
            ),
          ),
        if (_totalPoints == 0)
          Text(
            '目前沒有可分配的積分。完成更多練習後，就能繼續培育這隻精靈。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (_totalPoints > 0 && maxInvestable > 0)
          Semantics(
            liveRegion: true,
            child: Text.rich(
              TextSpan(
                style: Theme.of(context).textTheme.bodySmall,
                children: [
                  const TextSpan(text: '本階段還需 '),
                  TextSpan(
                    text: '${formatNumber(pointsUntilNextLevel)} 點',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: SpiritColors.ink,
                    ),
                  ),
                  const TextSpan(text: ' 即可升級；升級後可繼續投入剩餘積分。'),
                ],
              ),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                '本次投入',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            Text(
              '${formatNumber(points)} 點',
              style: const TextStyle(
                fontSize: SpiritText.heading,
                fontWeight: FontWeight.w700,
                color: SpiritColors.forest,
              ),
            ),
          ],
        ),
        Slider(
          value: points.toDouble(),
          min: maxInvestable == 0 ? 0 : 1,
          max: (maxInvestable == 0 ? 1 : maxInvestable).toDouble(),
          // One point per step while the range is small, so the slider can
          // actually land on a number; above that the divisions would be
          // finer than a fingertip and `null` lets it move continuously.
          divisions: maxInvestable > 1 && maxInvestable <= 100
              ? maxInvestable - 1
              : null,
          label: '${formatNumber(points)} 點',
          onChanged: maxInvestable == 0
              ? null
              : (value) => setState(() => _pointsToUse = value.round()),
        ),
        Row(
          children: [
            Text(
              maxInvestable == 0 ? '0' : '1',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const Spacer(),
            Text(
              '本階段最多 ${formatNumber(maxInvestable)}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        Row(
          spacing: SpiritSpace.x2,
          children: [
            for (final (label, ratio) in const [
              ('25%', 0.25),
              ('50%', 0.5),
              ('上限', 1.0),
            ])
              Expanded(
                child: SpiritButton(
                  label: label,
                  variant: SpiritButtonVariant.secondary,
                  size: SpiritButtonSize.sm,
                  onPressed: maxInvestable == 0
                      ? null
                      : () => setState(() {
                          final value = (maxInvestable * ratio).round();
                          _pointsToUse = value < 1 ? 1 : value;
                        }),
                ),
              ),
          ],
        ),
        SpiritButton(
          label: '確認投入',
          icon: Icons.auto_awesome,
          onPressed: maxInvestable == 0 || points < 1
              ? null
              : () => _confirmInvest(guardian, points, bonusPercent),
        ),
      ],
    );
  }

  Future<void> _confirmInvest(
    Guardian guardian,
    int points,
    int bonusPercent,
  ) async {
    final go = await showSpiritDialog<bool>(
      context: context,
      title: '確定要投入積分嗎？',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          SpiritCard(
            color: SpiritColors.cream,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('培育對象', style: Theme.of(context).textTheme.labelSmall),
                Text(
                  artworkFor(guardian.code)?.name ?? guardian.name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ),
          _TransactionSummary(
            available: _totalPoints,
            amount: points,
            label: '本次投入',
          ),
          // Rendered only where the rate is known and non-zero, so it takes
          // the rate rather than re-deriving entitlement.
          if (bonusPercent > 0)
            _MemberExperienceBonus(amount: points, bonusPercent: bonusPercent),
          if (_actionError != null)
            Text(
              _actionError!,
              style: const TextStyle(
                fontSize: SpiritText.small,
                color: SpiritColors.dangerText,
              ),
            ),
        ],
      ),
      actions: (dialogContext) => [
        SpiritButton(
          label: '取消',
          variant: SpiritButtonVariant.secondary,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        SpiritButton(
          label: '確認投入',
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    );
    if (go != true || !mounted) return;

    final api = context.read<AuthController>().api;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    PostApiGuardianByIdInvestResponse result;
    try {
      result = await api.postApiGuardianByIdInvest(
        id: guardian.id,
        body: investBody(points),
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _actionError = '投入失敗，請稍後再試一次。';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);

    // Whether to celebrate is read off the response, not predicted from
    // `points >= pointsUntilNextLevel`. That prediction was wrong for
    // exactly the people the growth bonus is for: with the bonus counted,
    // 2,273 points reach a 2,500 XP threshold, so a subscriber investing
    // anything in 2,273..2,499 levelled up on the server while the client
    // concluded they had not. Comparing levels cannot drift, and it is also
    // right when the client's own idea of entitlement is stale.
    if (result.guardian.level > guardian.level) {
      await _celebrate(guardian.code, result.guardian.level);
    }
    _refreshAfterAction();
  }

  Future<void> _celebrate(String code, int level) async {
    final shown = level > kMaxGuardianLevel ? kMaxGuardianLevel : level;
    // A short haptic instead of the web's confetti: a phone has a better
    // way to say 「something happened」 than thirty animated motes, and the
    // artwork changing is the reward.
    await HapticFeedback.mediumImpact();
    if (!mounted) return;
    await showSpiritDialog<void>(
      context: context,
      title: '精靈升級！',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          SpiritImage(code: code, level: shown, size: 180),
          SpiritBadge('LV$shown 解鎖', tone: SpiritBadgeTone.growth),
          Text(
            '${artworkFor(code)?.name ?? '精靈'}升級了！',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(
            '新的成長階段已解鎖，可以繼續投入積分培育精靈。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: (dialogContext) => [
        SpiritButton(
          label: '繼續培育',
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 精靈商店
  // -------------------------------------------------------------------------

  Widget _store(BuildContext context) {
    final vipAccess = resolveSubscriberOnly(
      context.watch<AuthController>().entitlementInput,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x2,
          children: [
            Text(
              'A NEW BEGINNING',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: SpiritColors.leaf,
                letterSpacing: 1.2,
              ),
            ),
            Text('選擇一顆精靈之蛋', style: Theme.of(context).textTheme.titleLarge),
            Text(
              '使用練習累積的積分兌換蛋，選擇你想支持的公益主題，'
              '開始一段新的培育旅程。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                height: SpiritText.leadingRelaxed,
              ),
            ),
            SpiritBadge(
              '可使用 ${formatNumber(_totalPoints)} 點',
              tone: SpiritBadgeTone.growth,
            ),
          ],
        ),
        if (_totalPoints == 0)
          NoticeBox(
            tone: NoticeTone.warning,
            title: '目前還沒有可使用的積分',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpiritSpace.x2,
              children: [
                const Text(
                  '商品仍可先瀏覽。完成練習累積積分後，就能回來兌換喜歡的蛋。',
                  style: TextStyle(
                    fontSize: SpiritText.small,
                    height: SpiritText.leadingRelaxed,
                    color: SpiritColors.goldInk,
                  ),
                ),
                SpiritButton(
                  label: '前往練習',
                  size: SpiritButtonSize.sm,
                  onPressed: () => context.go(Routes.adaptive),
                ),
              ],
            ),
          ),
        for (final egg in _species)
          _StoreCard(
            egg: egg,
            availablePoints: _totalPoints,
            vipAccess: vipAccess,
            busy: _busy,
            onRedeem: () => _confirmRedeem(egg, vipAccess),
          ),
      ],
    );
  }

  Future<void> _confirmRedeem(GuardianSpecies egg, bool? vipAccess) async {
    // Both of these are frontend product gates; `POST /store/redeem`
    // enforces each of them itself. Keeping them beside the mutation as
    // well as on the card prevents a dialog opened under stale state from
    // submitting.
    //
    // `betaLocked` first, matching the card: for the VIP egg under beta the
    // membership sentence is the wrong thing to say.
    if (egg.betaLocked) {
      setState(() => _actionError = '這顆蛋要等正式版才能兌換。');
      return;
    }
    if (egg.requiresSubscription && vipAccess != true) {
      setState(() => _actionError = '這顆 VIP 蛋僅限訂閱會員兌換。');
      return;
    }

    final go = await showSpiritDialog<bool>(
      context: context,
      title: '確定要兌換這顆蛋嗎？',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          Row(
            spacing: SpiritSpace.x3,
            children: [
              SpiritImage(code: egg.code, level: 1, size: 72),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      egg.category?.name ?? kAnyCategoryLabel,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    Text(
                      egg.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      '將使用 ${formatNumber(egg.cost)} 點',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          _TransactionSummary(
            available: _totalPoints,
            amount: egg.cost,
            label: '本次兌換',
          ),
          if (_actionError != null)
            Text(
              _actionError!,
              style: const TextStyle(
                fontSize: SpiritText.small,
                color: SpiritColors.dangerText,
              ),
            ),
        ],
      ),
      actions: (dialogContext) => [
        SpiritButton(
          label: '取消',
          variant: SpiritButtonVariant.secondary,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        SpiritButton(
          label: '確認兌換',
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    );
    if (go != true || !mounted) return;

    final api = context.read<AuthController>().api;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await api.postApiStoreRedeem(body: redeemBody(egg.id));
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _actionError = '兌換失敗，請確認積分是否足夠後再試一次。';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _refreshAfterAction();
  }

  // -------------------------------------------------------------------------
  // 我的圖鑑
  // -------------------------------------------------------------------------

  Widget _collection(BuildContext context) {
    // Started species first, so the collection opens on what the user has
    // actually been growing.
    final collection = [..._species]
      ..sort((a, b) {
        final left = (b.level ?? 0) > 0 ? 1 : 0;
        final right = (a.level ?? 0) > 0 ? 1 : 0;
        return left - right;
      });
    final unlocked = collection.fold<int>(
      0,
      (sum, item) => sum + (item.level ?? 0),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x2,
          children: [
            Text(
              'THE GROWTH COLLECTION',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: SpiritColors.leaf,
                letterSpacing: 1.2,
              ),
            ),
            Text('我的精靈圖鑑', style: Theme.of(context).textTheme.titleLarge),
            Text(
              '收藏每一隻精靈的成長足跡。已解鎖的階段可以點擊放大查看。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            SpiritBadge(
              // Over every species, including the ones beta is not
              // selling: that is the pre-beta arithmetic, and the shop
              // says why some are locked.
              '已解鎖圖鑑 $unlocked / ${collection.length * kMaxGuardianLevel}',
              tone: SpiritBadgeTone.growth,
            ),
          ],
        ),
        if (_guardians.isEmpty)
          SpiritPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x4,
              children: [
                const SpiritImage(code: '', level: 1, locked: true, size: 140),
                Text(
                  '你的圖鑑還是空的',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  '兌換並培育精靈後，每個解鎖的成長階段都會收藏在這裡。',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                SpiritButton(
                  label: '前往精靈商店',
                  onPressed: () => setState(() => _tab = _Tab.store),
                ),
              ],
            ),
          ),
        for (final series in collection) _CollectionSeries(series: series),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Pieces
// ---------------------------------------------------------------------------

class _Hero extends StatelessWidget {
  const _Hero({required this.points});

  final int points;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      // The vines are the webapp's own assets, fetched rather than bundled,
      // and decorative: they draw nothing if they fail.
      const Positioned(
        top: -10,
        left: -30,
        child: DecorativeImage(
          path: kPointsVineTopLeftPath,
          width: 180,
          opacity: 0.5,
        ),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          Text('精靈養成', style: Theme.of(context).textTheme.headlineSmall),
          Text(
            '將智慧練習成果化為積分，兌換經驗值，讓精靈逐步成長。',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
          ),
          SpiritCard(
            color: SpiritColors.cream,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '目前積分',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                Text(
                  formatNumber(points),
                  style: const TextStyle(
                    fontSize: SpiritText.title,
                    fontWeight: FontWeight.w800,
                    color: SpiritColors.forest,
                  ),
                ),
                Text(' 點', style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    ],
  );
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  static const _steps = <(String, String)>[
    ('完成練習', '完成題目並累積學習成果'),
    ('累積積分', '把每次練習轉換成可使用的積分'),
    ('兌換蛋', '在精靈商店選擇喜歡的精靈'),
    ('培育精靈', '投入積分，解鎖不同成長階段'),
    ('解鎖公益支持', '滿級後支持相應主題的公益計畫'),
  ];

  @override
  Widget build(BuildContext context) => SpiritPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        Text(
          'HOW IT WORKS',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: SpiritColors.leaf,
            letterSpacing: 1.2,
          ),
        ),
        Text('培育精靈的旅程', style: Theme.of(context).textTheme.titleLarge),
        for (final (index, (title, description)) in _steps.indexed)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x3,
            children: [
              Text(
                '0${index + 1}',
                style: const TextStyle(
                  fontSize: SpiritText.subtitle,
                  fontWeight: FontWeight.w800,
                  color: SpiritColors.gold,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    Text(
                      description,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
      ],
    ),
  );
}

/// The five stages, locked until reached.
class _GrowthTrack extends StatelessWidget {
  const _GrowthTrack({
    required this.code,
    required this.unlockedLevel,
    required this.xp,
    required this.nextLevelXp,
  });

  final String code;
  final int unlockedLevel;
  final int xp;
  final int? nextLevelXp;

  @override
  Widget build(BuildContext context) {
    final stages = artworkFor(code)?.stages ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x3,
      children: [
        for (var level = 1; level <= kMaxGuardianLevel; level++)
          _GrowthRow(
            code: code,
            level: level,
            state: growthStageState(level, unlockedLevel, kMaxGuardianLevel),
            label: level <= stages.length ? stages[level - 1] : 'LV$level',
            xp: xp,
            nextLevelXp: nextLevelXp,
          ),
      ],
    );
  }
}

class _GrowthRow extends StatelessWidget {
  const _GrowthRow({
    required this.code,
    required this.level,
    required this.state,
    required this.label,
    required this.xp,
    required this.nextLevelXp,
  });

  final String code;
  final int level;
  final GrowthStageState state;
  final String label;
  final int xp;
  final int? nextLevelXp;

  @override
  Widget build(BuildContext context) => SpiritCard(
    color: state == GrowthStageState.locked
        ? SpiritColors.mist
        : SpiritColors.paper,
    child: Row(
      spacing: SpiritSpace.x3,
      children: [
        SpiritImage(
          code: code,
          level: level,
          locked: state == GrowthStageState.locked,
          size: 56,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x1,
            children: [
              Row(
                spacing: SpiritSpace.x2,
                children: [
                  Text(
                    'LV$level',
                    style: const TextStyle(
                      fontSize: SpiritText.small,
                      fontWeight: FontWeight.w700,
                      color: SpiritColors.forest,
                    ),
                  ),
                  Text(switch (state) {
                    GrowthStageState.locked => '尚未解鎖',
                    GrowthStageState.growing => '培育中',
                    GrowthStageState.reached => label,
                  }, style: Theme.of(context).textTheme.labelSmall),
                ],
              ),
              // Only the stage actually being grown carries a bar: a full
              // one under a finished stage and an empty one under a locked
              // stage both say less than the word beside them.
              if (state == GrowthStageState.growing && nextLevelXp != null)
                SpiritProgress(
                  value: xp,
                  max: nextLevelXp!,
                  label: 'LV$level 成長經驗',
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _StoreCard extends StatelessWidget {
  const _StoreCard({
    required this.egg,
    required this.availablePoints,
    required this.vipAccess,
    required this.busy,
    required this.onRedeem,
  });

  final GuardianSpecies egg;
  final int availablePoints;

  /// Three-state: null is 「sync has not answered」, which is not 「not a
  /// subscriber」.
  final bool? vipAccess;

  final bool busy;
  final VoidCallback onRedeem;

  @override
  Widget build(BuildContext context) {
    final canAfford = availablePoints >= egg.cost;
    // The flag, not the code: a second subscriber-only egg would need no
    // change here, and renaming this one's code cannot unlock it.
    final isVip = egg.requiresSubscription;
    // Not for sale yet, as the server reports it. It outranks the
    // subscriber rule on this card: an egg beta is not selling at all has
    // nothing to say about membership, and 「成為訂閱會員後即可兌換」 would
    // point at a /subscription that sells nothing under beta.
    final betaLocked = egg.betaLocked;
    final checkingVip = isVip && !betaLocked && vipAccess == null;
    final vipLocked = isVip && !betaLocked && vipAccess == false;

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          Center(child: SpiritImage(code: egg.code, level: 1, size: 140)),
          Text(
            egg.category?.name ?? kAnyCategoryLabel,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: SpiritColors.leaf,
              letterSpacing: 1.2,
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x2,
            children: [
              Expanded(
                child: Text(
                  egg.name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (isVip) const SpiritBadge('VIP', tone: SpiritBadgeTone.growth),
              SpiritBadge(
                egg.owned ? '已擁有' : '未取得',
                tone: egg.owned
                    ? SpiritBadgeTone.complete
                    : SpiritBadgeTone.neutral,
              ),
            ],
          ),
          Text(
            isVip ? '訂閱會員可取得的限定精靈；滿級後可任選公益類別支持。' : '孵化並培育這顆蛋，逐步解鎖精靈與牠的專屬棲地。',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
          ),
          if (betaLocked && !egg.owned)
            Text(
              'beta 版先開放部分精靈，其餘會在正式版開放兌換。',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          if (vipLocked && !egg.owned)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpiritSpace.x2,
              children: [
                Text(
                  '成為訂閱會員後即可兌換。',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                SpiritButton(
                  label: '查看訂閱方案',
                  variant: SpiritButtonVariant.quiet,
                  size: SpiritButtonSize.sm,
                  onPressed: () => context.go(Routes.subscription),
                ),
              ],
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '兌換所需',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
              Text(
                '${formatNumber(egg.cost)} 點',
                style: const TextStyle(
                  fontSize: SpiritText.body,
                  fontWeight: FontWeight.w700,
                  color: SpiritColors.goldInk,
                ),
              ),
            ],
          ),
          // Not for an egg beta is not selling: 「還差 N 點」 invites
          // someone to go and earn points this card will not take.
          if (!egg.owned && !canAfford && !betaLocked) ...[
            SpiritProgress(
              value: availablePoints,
              max: egg.cost,
              label: '${egg.name}兌換積分',
            ),
            Text(
              '還差 ${formatNumber(egg.cost - availablePoints)} 點',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
          SpiritButton(
            label: egg.owned
                ? '已擁有'
                : betaLocked
                ? '正式版才能購買'
                : checkingVip
                ? '確認會員狀態…'
                : vipLocked
                ? '訂閱會員限定'
                : canAfford
                ? '兌換'
                : '積分不足',
            variant: egg.owned
                ? SpiritButtonVariant.secondary
                : SpiritButtonVariant.primary,
            onPressed:
                egg.owned ||
                    betaLocked ||
                    !canAfford ||
                    checkingVip ||
                    vipLocked ||
                    busy
                ? null
                : onRedeem,
          ),
        ],
      ),
    );
  }
}

class _CollectionSeries extends StatelessWidget {
  const _CollectionSeries({required this.series});

  final GuardianSpecies series;

  @override
  Widget build(BuildContext context) {
    final unlockedLevel = series.level ?? 0;
    final definition = artworkFor(series.code);
    final name = definition?.name ?? series.name;
    final isVip = series.requiresSubscription;

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          Text(
            isVip
                ? '訂閱會員專屬'
                      '${series.category == null ? '（$kAnyCategoryLabel）' : ''}'
                : series.category?.name ?? kAnyCategoryLabel,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: isVip ? SpiritColors.goldInk : SpiritColors.leaf,
              letterSpacing: 1.2,
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              SpiritBadge(
                '${unlockedLevel == kMaxGuardianLevel
                    ? '已完成'
                    : unlockedLevel > 0
                    ? '進行中'
                    : '未取得'}'
                ' · $unlockedLevel / $kMaxGuardianLevel',
                tone: unlockedLevel == kMaxGuardianLevel
                    ? SpiritBadgeTone.complete
                    : SpiritBadgeTone.neutral,
              ),
            ],
          ),
          Wrap(
            spacing: SpiritSpace.x2,
            runSpacing: SpiritSpace.x2,
            children: [
              for (var stage = 1; stage <= kMaxGuardianLevel; stage++)
                _CollectionCell(
                  code: series.code,
                  name: name,
                  category: series.category?.name ?? kAnyCategoryLabel,
                  stage: stage,
                  unlocked: stage <= unlockedLevel,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CollectionCell extends StatelessWidget {
  const _CollectionCell({
    required this.code,
    required this.name,
    required this.category,
    required this.stage,
    required this.unlocked,
  });

  final String code;
  final String name;
  final String category;
  final int stage;
  final bool unlocked;

  @override
  Widget build(BuildContext context) => SpiritCard(
    padding: const EdgeInsets.all(SpiritSpace.x2),
    color: unlocked ? SpiritColors.paper : SpiritColors.mist,
    onTap: !unlocked
        ? null
        : () => showSpiritDialog<void>(
            context: context,
            title: '$name · LV$stage',
            builder: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x2,
              children: [
                Text(category, style: Theme.of(context).textTheme.labelSmall),
                SpiritImage(code: code, level: stage, size: 220),
              ],
            ),
          ),
    child: Column(
      spacing: SpiritSpace.x1,
      children: [
        SpiritImage(code: code, level: stage, locked: !unlocked, size: 64),
        Text(
          'LV$stage',
          style: const TextStyle(
            fontSize: SpiritText.caption,
            fontWeight: FontWeight.w700,
            color: SpiritColors.forest,
          ),
        ),
        Text(
          unlocked ? '已解鎖' : '尚未解鎖',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    ),
  );
}

class _TransactionSummary extends StatelessWidget {
  const _TransactionSummary({
    required this.available,
    required this.amount,
    required this.label,
  });

  final int available;
  final int amount;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: SpiritSpace.x1,
    children: [
      _Line(label: '目前積分', value: '${formatNumber(available)} 點'),
      _Line(label: label, value: '− ${formatNumber(amount)} 點'),
      _Line(
        label: '${label == '本次兌換' ? '兌換' : '投入'}後剩餘',
        value:
            '${formatNumber(available - amount < 0 ? 0 : available - amount)} 點',
        strong: true,
      ),
    ],
  );
}

class _MemberExperienceBonus extends StatelessWidget {
  const _MemberExperienceBonus({
    required this.amount,
    required this.bonusPercent,
  });

  final int amount;
  final int bonusPercent;

  @override
  Widget build(BuildContext context) {
    final total = investmentXp(amount, bonusPercent);
    return NoticeBox(
      tone: NoticeTone.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x1,
        children: [
          SpiritBadge('訂閱會員 +$bonusPercent%', tone: SpiritBadgeTone.growth),
          _Line(label: '原始培育經驗', value: '${formatNumber(amount)} XP'),
          _Line(label: '會員額外經驗', value: '+ ${formatNumber(total - amount)} XP'),
          _Line(
            label: '預計獲得經驗',
            value: '${formatNumber(total)} XP',
            strong: true,
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value, this.strong = false});

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(label, style: Theme.of(context).textTheme.labelSmall),
      ),
      Text(
        value,
        style: TextStyle(
          fontSize: SpiritText.small,
          fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
          color: strong ? SpiritColors.forest : SpiritColors.ink,
        ),
      ),
    ],
  );
}

/// The panel that explains the second half of 「Learn for Good」.
///
/// **The amount is read from the API, not written here.** It used to be a
/// hardcoded `NT$10` on the web, which went stale the moment the backend's
/// `DONATION_AMOUNT` moved -- and a figure quoted next to a promise is the
/// worst place to keep a second copy of it. `/api/info/donation` is public,
/// so this works signed in or not, and the number it reports is the same one
/// `POST /api/donation` would freeze into a new row.
///
/// Nothing is rendered in place of the amount while it loads, rather than a
/// placeholder figure: a wrong number here reads as a commitment.
class _SupportNote extends StatefulWidget {
  const _SupportNote();

  @override
  State<_SupportNote> createState() => _SupportNoteState();
}

class _SupportNoteState extends State<_SupportNote> {
  int? _amount;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AuthController>().api;
    try {
      // limit=1 because only `summary` is wanted; the batch list on this
      // response is what the public screen is for.
      final res = await api.getApiInfoDonation(query: {'limit': 1});
      if (mounted) setState(() => _amount = res.summary.donationAmount);
    } catch (_) {
      // Left null: the panel still explains the mechanism, it just does
      // not quote a figure it could not confirm.
    }
  }

  @override
  Widget build(BuildContext context) => SpiritPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x3,
      children: [
        Text(
          'Learn for Good',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: SpiritColors.leaf,
            letterSpacing: 1.2,
          ),
        ),
        Text('讓學習成果，成為一份真實的支持', style: Theme.of(context).textTheme.titleLarge),
        Text(
          '每完成一隻精靈的最高階段，平台營運者就會以個人名義捐出款項，'
          '支持與精靈主題相關的公益機構。',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
        ),
        SpiritCard(
          color: SpiritColors.cream,
          child: Row(
            spacing: SpiritSpace.x3,
            children: [
              const Icon(
                Icons.grass,
                size: SpiritSizes.iconLg,
                color: SpiritColors.leaf,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '完成 LV5，營運者捐出',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    Text(
                      _amount == null
                          ? 'NT\$—'
                          : 'NT\$${formatNumber(_amount!)}',
                      style: const TextStyle(
                        fontSize: SpiritText.title,
                        fontWeight: FontWeight.w800,
                        color: SpiritColors.forest,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SpiritButton(
          label: '查看公開捐款紀錄',
          variant: SpiritButtonVariant.secondary,
          size: SpiritButtonSize.sm,
          onPressed: () => context.go(Routes.impact),
        ),
        Text(
          '實際受贈機構、捐款時間與執行方式，將依當期公益計畫為準。'
          '營運者會定期彙整撥款，完成並取得證明文件後公布於公開捐款頁。'
          '本活動中的積分與培育行為不等同於使用者直接捐款，'
          '亦不提供捐款收據或稅務抵扣憑證。'
          '每筆提撥金額以確認支持對象的當下為準，後續調整不影響已確認的紀錄。',
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(height: SpiritText.leadingRelaxed),
        ),
      ],
    ),
  );
}
