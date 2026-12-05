import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/api_error.dart';
import '../api/generated/models.dart';
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../core/beta.dart';
import '../core/invest.dart';
import '../core/number_format.dart';
import '../core/subscription.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/remote_svg.dart';
import '../widgets/ui.dart';
import 'checkout_page.dart';

/// 訂閱方案 -- `webapp/app/subscription/` (page, `SubscriptionPageClient`,
/// `BetaNotice`, `benefits`).
///
/// **No price is written in this file.** Every amount comes from
/// `GET /api/info/plans` and every XP rate from `GET /api/info/growth`,
/// because the number on screen has to be the number the server signs into
/// the ECPay order and the number it later grants. A plan whose amount has
/// not arrived is shown without one and cannot be bought.
class SubscriptionPage extends StatefulWidget {
  const SubscriptionPage({super.key});

  @override
  State<SubscriptionPage> createState() => _SubscriptionPageState();
}

class _SubscriptionPageState extends State<SubscriptionPage> {
  int? _bonusPercent;
  bool _bonusFailed = false;

  @override
  void initState() {
    super.initState();
    _loadBonus();
  }

  /// The subscriber XP-bonus rate, as a whole percentage.
  ///
  /// Read once here and passed down, because two sections state it -- the
  /// spirit panel and the FAQ's worked example -- and two reads could show
  /// two rates on one screen.
  ///
  /// This app holds no copy of the number, for the reason it holds no
  /// prices: this screen advertises the benefit, the box screen states the
  /// XP an investment will earn before it is made, and the server grants it
  /// afterwards. A rate written down here is a rate that can advertise one
  /// thing while another is granted -- and the user sees both numbers. So
  /// null means **not known yet**, and a section showing it states no rate
  /// rather than a plausible one.
  Future<void> _loadBonus() async {
    final api = context.read<AuthController>().api;
    try {
      final growth = await api.getApiInfoGrowth();
      if (mounted) {
        setState(() => _bonusPercent = growth.subscriberXpBonusPercent);
      }
    } catch (_) {
      if (mounted) setState(() => _bonusFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) => AppShell(
    child: PageBody(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x6,
        children: [
          PageHeading(title: isBetaMode() ? '公開測試中' : '訂閱方案'),
          // Beta closes this screen rather than removing it: the link is in
          // the footer and in anyone's bookmarks, and a route that explains
          // itself is worth more than one that disappears. It also answers
          // the question someone arriving here actually has -- how much is
          // it -- with the true answer for now, which is nothing.
          if (isBetaMode()) const _BetaNotice() else const _PlanChooser(),
          const _AnalysisSection(),
          _SpiritSection(bonusPercent: _bonusPercent, failed: _bonusFailed),
          _FaqSection(bonusPercent: _bonusPercent),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// 訂閱包含
// ---------------------------------------------------------------------------

/// What paid access includes, as a flat list.
///
/// Stated once because two things show it: the plan card lists it as
/// 訂閱包含, and the beta notice that replaces that card lists the same four
/// as what beta opens for free. A copy in each would let beta advertise a
/// feature the paywall no longer covers, or miss one it does.
const _benefitSummary = <(String, IconData)>[
  ('完整進階學習分析', Icons.bar_chart),
  ('錯題筆記', Icons.edit_note),
  ('訂閱限定精靈', Icons.auto_awesome),
  ('精靈培養 XP 加成', Icons.bolt),
];

class _BenefitSummary extends StatelessWidget {
  const _BenefitSummary({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x3,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleLarge),
      for (final (label, icon) in _benefitSummary)
        Row(
          spacing: SpiritSpace.x2,
          children: [
            Icon(icon, size: SpiritSizes.iconMd, color: SpiritColors.leaf),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: SpiritText.small,
                  fontWeight: FontWeight.w600,
                  color: SpiritColors.ink,
                ),
              ),
            ),
          ],
        ),
    ],
  );
}

/// What this screen is while beta mode is on.
///
/// Deliberately offers no way to pay: beta is the state where every paid
/// feature is already open, so a price would be a charge for something the
/// user already has. Says no launch date and names no price -- both would be
/// a promise this screen cannot keep, and both would still be here, stale,
/// after launch.
class _BetaNotice extends StatelessWidget {
  const _BetaNotice();

  @override
  Widget build(BuildContext context) => SpiritCard(
    padding: const EdgeInsets.all(SpiritSpace.x6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x6,
      children: [
        const _BenefitSummary(title: 'beta 期間，付費功能全部免費開放'),
        NoticeBox(
          child: Text(
            '公開測試期間不開放訂閱，也不會向你收取任何費用。'
            '上方功能現在就能直接使用，不需要訂閱或付款。'
            '正式推出訂閱方案前，我們會另行公告。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              height: SpiritText.leadingRelaxed,
              color: SpiritColors.infoText,
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: SpiritSpace.x3,
          children: [
            Text('想先試用的話，從這裡開始：', style: Theme.of(context).textTheme.bodySmall),
            SpiritButton(
              label: '查看學習分析',
              onPressed: () => context.go(Routes.analysis),
            ),
          ],
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// 方案
// ---------------------------------------------------------------------------

/// What to say when the server refuses a checkout.
///
/// [planOffer] already hides the buttons the server would refuse, so this is
/// not a second copy of that rule but the other half of it: the codes here
/// are the ones the screen cannot predict from its own state.
///
/// `PENDING_DAY_PASS` is why it exists. An unpaid day-pass slip is invisible
/// to this screen -- it would have to fetch the purchase list to know -- so a
/// user holding one was told to try again later, advice that came true only
/// once the slip expired, and never at all while a `created` row could not
/// expire.
const _checkoutErrors = <String, String>{
  'ALREADY_SUBSCRIBED': '你已經在使用這個方案了。',
  'PENDING_DAY_PASS':
      '你有一筆天數方案的款項還沒付完。'
      '請先完成付款，或等繳費期限過了再訂閱。',
  'ALREADY_ENTITLED': '你目前的付費期間還沒結束，到期後才能開始自動續訂。',
  'CANCEL_AUTORENEW_FIRST': '請先關閉自動續訂，再購買天數方案。',
  'PAYMENT_METHOD_REQUIRED': '請先選擇付款方式。',
};

class _PlanChooser extends StatefulWidget {
  const _PlanChooser();

  @override
  State<_PlanChooser> createState() => _PlanChooserState();
}

class _PlanChooserState extends State<_PlanChooser> {
  String _selectedPlan = 'monthly';

  /// Only sent for a day pass. The recurring plan takes none -- ECPay's
  /// 定期定額 is credit-card only, which is the reason the passes exist.
  String _selectedMethod = 'Credit';

  SubscriptionView? _view;
  Map<String, int>? _amounts;
  bool _amountsFailed = false;
  bool _statusLoading = false;
  String? _statusError;
  bool _submitting = false;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    _loadStatus();
    _loadAmounts();
  }

  Future<void> _loadStatus() async {
    final auth = context.read<AuthController>();
    if (auth.user == null) {
      // A signed-out visitor reads this screen for the prices, so the state
      // is "free" rather than a loading spinner that never resolves.
      setState(() {
        _view = const SubscriptionView(kind: SubscriptionViewKind.free);
        _statusError = null;
      });
      return;
    }
    setState(() {
      _statusLoading = true;
      _statusError = null;
    });
    try {
      final results = await Future.wait([
        auth.api.getApiSubscriptionMe(),
        auth.api.getApiSubscriptionHistory(),
      ]);
      if (!mounted) return;
      final next = deriveSubscriptionView(
        results[0] as SubscriptionStatus,
        results[1] as List<SubscriptionHistoryItem>,
      );
      setState(() {
        _view = next;
        if (getSubscriptionPlan(next.planCode) != null) {
          _selectedPlan = next.planCode!;
        }
        _syncSelectionToOffers();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _view = null;
        _statusError = '無法載入訂閱狀態，請重新載入後再試。';
      });
    } finally {
      if (mounted) setState(() => _statusLoading = false);
    }
  }

  Future<void> _loadAmounts() async {
    final api = context.read<AuthController>().api;
    try {
      final plans = await api.getApiInfoPlans();
      if (!mounted) return;
      final amounts = planAmounts(plans);
      setState(() {
        _amounts = amounts;
        _amountsFailed = amounts == null;
      });
    } catch (_) {
      if (mounted) setState(() => _amountsFailed = true);
    }
  }

  /// The default selection is the monthly plan, which a pass holder is not
  /// allowed to buy. Landing on a disabled card with a disabled button reads
  /// as a broken screen, so move to the first plan that is actually on offer
  /// once the state is known.
  void _syncSelectionToOffers() {
    final view = _view;
    if (view == null) return;
    if (planOffer(view, getSubscriptionPlan(_selectedPlan)!).allowed) return;
    for (final plan in subscriptionPlans) {
      if (planOffer(view, plan).allowed) {
        _selectedPlan = plan.code;
        return;
      }
    }
  }

  SubscriptionPlan get _selected =>
      getSubscriptionPlan(_selectedPlan) ?? subscriptionPlans.first;

  PlanOffer? get _offer {
    final view = _view;
    return view == null ? null : planOffer(view, _selected);
  }

  int? get _selectedAmount => _amounts?[_selected.code];

  /// The day paid access runs out, for the three views that have one.
  String? get _entitlementEndsAt => switch (_view?.kind) {
    SubscriptionViewKind.active ||
    SubscriptionViewKind.cancelled ||
    SubscriptionViewKind.unmanaged => _view!.entitlementEndsAt,
    _ => null,
  };

  bool get _resuming => _offer?.action == PlanOfferAction.resume;

  /// Starts the purchase, then hands the signed order to the WebView.
  ///
  /// Replacing an existing agreement is confirmed before this runs, because
  /// stopping it is irreversible -- ECPay cannot re-enable one, and
  /// abandoning the payment page afterwards leaves the user with no
  /// auto-renew at all.
  Future<void> _startCheckout() async {
    final api = context.read<AuthController>().api;
    final amount = _selectedAmount;
    if (amount == null) return;
    setState(() {
      _submitting = true;
      _actionError = null;
    });
    try {
      final checkout = await api.postApiPaymentCheckout(
        body: checkoutBody(
          plan: _selected.code,
          // Omitted for the recurring plan, where it is meaningless, and
          // required for a pass -- the backend refuses one without it
          // rather than guessing, because the order's expiry parameter
          // depends on which method it is.
          method: _selected.kind == SubscriptionPlanKind.dayPass
              ? _selectedMethod
              : null,
        ),
      );
      if (!mounted) return;
      setState(() => _submitting = false);
      context.go(
        Routes.checkout,
        extra: CheckoutRequest.fromResponse(
          checkout,
          planName: _selected.name,
          amount: amount,
        ),
      );
    } on ApiError catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _actionError =
            (error.code == null ? null : _checkoutErrors[error.code!]) ??
            '無法前往付款頁面，請稍後再試。';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _actionError = '無法前往付款頁面，請稍後再試。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final view = _view;
    final statePending = auth.loading || _statusLoading;
    final canChoosePlan =
        !statePending &&
        _statusError == null &&
        view?.kind != SubscriptionViewKind.paymentFailed;
    final managed =
        view?.kind == SubscriptionViewKind.active ||
        view?.kind == SubscriptionViewKind.cancelled;
    final currentPlanCode = managed ? view!.planCode : null;

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x6,
        children: [
          if (view != null) _CurrentSummary(view: view),
          const _BenefitSummary(title: '訂閱包含'),

          // Headed and ruled off because the payment-method group below
          // looks the same: without a heading the two read as one list, and
          // a payment method looks like another plan.
          _ChoiceBlock(
            heading: '方案',
            children: [
              for (final plan in subscriptionPlans)
                _PlanOption(
                  plan: plan,
                  amount: _amounts?[plan.code],
                  amountsFailed: _amountsFailed,
                  selected: _selectedPlan == plan.code,
                  isCurrent: plan.code == currentPlanCode,
                  // Still selectable while the state loads: the offer is
                  // null then, and disabling everything would make the
                  // screen flicker shut and open again.
                  blocked: view != null && !planOffer(view, plan).allowed,
                  enabled: canChoosePlan,
                  onSelect: () => setState(() => _selectedPlan = plan.code),
                ),
            ],
          ),

          // Shown only for a day pass, and sent to ECPay as a fixed
          // `ChoosePayment` rather than letting their page offer
          // everything. Two reasons, both from their own documentation:
          // they add and change payment methods over time, so a fixed value
          // keeps the result notifications predictable; and the expiry
          // parameter differs per method -- `StoreExpireDate` means minutes
          // for a store code but days for a barcode -- so the order cannot
          // be built correctly until the method is known.
          if (_selected.kind == SubscriptionPlanKind.dayPass)
            _ChoiceBlock(
              heading: '付款方式',
              children: [
                for (final method in dayPassPaymentMethods)
                  _MethodOption(
                    method: method,
                    selected: _selectedMethod == method.value,
                    enabled: canChoosePlan,
                    onSelect: () =>
                        setState(() => _selectedMethod = method.value),
                  ),
              ],
            ),

          _action(context, statePending, view),
        ],
      ),
    );
  }

  Widget _action(
    BuildContext context,
    bool statePending,
    SubscriptionView? view,
  ) {
    final body = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed);

    if (statePending) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          Semantics(liveRegion: true, child: Text('正在載入訂閱狀態…', style: body)),
          const SpiritButton(
            label: '開始訂閱',
            size: SpiritButtonSize.lg,
            onPressed: null,
          ),
        ],
      );
    }

    if (_statusError != null) {
      return ErrorStateView(message: _statusError!, onRetry: _loadStatus);
    }

    if (view?.kind == SubscriptionViewKind.paymentFailed) {
      return Text('付款狀態需要處理，目前無法開始或變更方案。', style: body);
    }

    final signedIn = context.read<AuthController>().user != null;
    final offer = _offer;
    final selected = _selected;
    final endsAt = _entitlementEndsAt;

    // Ordered by what is being bought, not by what the user already has: a
    // day pass behaves the same whatever state they are in, and testing
    // `cancelled` first used to show somebody buying a pass the copy for
    // resubscribing.
    final List<Widget> copy;
    if (!signedIn) {
      copy = [Text('請先登入，才能開始訂閱。', style: body)];
    } else if (offer != null && !offer.allowed) {
      // Refused by the same rule the server enforces. Each one names the
      // way out, because a disabled card that explains nothing reads as a
      // broken screen.
      copy = [
        Text(switch (offer.refusal) {
          PlanOfferRefusal.autoRenewLive =>
            '目前是自動續訂中，無法同時購買天數型方案。'
                '請先到個人資料頁取消自動續訂——'
                '已付費的天數不會損失，取消後購買的天數會接在到期日之後。',
          _ when endsAt != null =>
            '目前的權益可使用至 ${formatTaiwanDate(endsAt)}，'
                '這段期間無法另外開始月繳訂閱。'
                '想延長使用期限可以直接加購天數型方案，天數會接在到期日之後。',
          _ => '目前的訂閱狀態無法購買這個方案。',
        }, style: body),
      ];
    } else if (selected.kind == SubscriptionPlanKind.dayPass) {
      copy = [
        Text(
          '${selected.name}為一次付費，不會自動續訂。'
          '天數會接在你目前的期限之後，已付費的天數不會損失。',
          style: body,
        ),
        if (_selectedMethod != 'Credit')
          Text(
            '繳費後才會開通，可能需要幾分鐘到幾小時。'
            '代碼或虛擬帳號可在個人資料頁再次查看，逾期未繳則自動失效。'
            // ECPay's refund API covers credit card only; a counter or
            // transfer payment can be refunded by hand in their back
            // office at best, so saying so before the money moves is the
            // honest order.
            '非信用卡付款恕不提供線上退款。',
            style: body,
          ),
      ];
    } else if (_resuming) {
      // Restarting the plan whose paid period is still running. A new
      // agreement either way -- ECPay cannot restart a cancelled one -- so
      // the charge is immediate and the period it buys queues behind the one
      // already paid for.
      copy = [
        Text(
          '${endsAt == null ? '' : '原訂閱權益可使用至 ${formatTaiwanDate(endsAt)}，這些天數不會損失。'}'
          '恢復自動續訂會立即扣款，新的訂閱期間接在原本的到期日之後開始。',
          style: body,
        ),
      ];
    } else {
      copy = [
        Text(
          '${selected.name}將${selected.renewalLabel ?? ''}自動續訂；'
          '${view?.kind == SubscriptionViewKind.active ? '可至個人資料頁取消續訂。' : '訂閱後可至個人資料頁取消續訂。'}',
          style: body,
        ),
      ];
    }

    final alreadyOnThisPlan =
        view?.kind == SubscriptionViewKind.active &&
        selected.code == (managedPlanCode(view)) &&
        selected.kind == SubscriptionPlanKind.recurring;

    // A purchase is never offered at a price the server has not confirmed:
    // the amount shown has to be the amount that gets charged.
    final canSubscribe =
        signedIn &&
        offer != null &&
        offer.allowed &&
        _selectedAmount != null &&
        !_submitting;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x3,
      children: [
        ...copy,
        if (_amountsFailed)
          Semantics(
            liveRegion: true,
            child: Text(
              '暫時無法取得方案價格，請重新整理後再試。',
              style: body?.copyWith(color: SpiritColors.dangerText),
            ),
          ),
        if (_actionError != null)
          Semantics(
            liveRegion: true,
            child: Text(
              _actionError!,
              style: body?.copyWith(color: SpiritColors.dangerText),
            ),
          ),
        SpiritButton(
          label: alreadyOnThisPlan
              ? '目前使用此方案'
              : _resuming
              ? '恢復自動續訂'
              : selected.kind == SubscriptionPlanKind.dayPass
              ? '購買 ${selected.name}'
              : '開始訂閱',
          loadingLabel: '前往付款…',
          loading: _submitting,
          size: SpiritButtonSize.lg,
          onPressed: canSubscribe
              ? () {
                  // Resuming charges today for a period that starts when
                  // the one already paid for runs out, which is worth
                  // saying before the card is taken. Everything else goes
                  // straight on: ECPay's own payment page is the next step
                  // and nothing here is irreversible.
                  if (_resuming) {
                    _confirmResume();
                  } else {
                    _startCheckout();
                  }
                }
              : null,
        ),
      ],
    );
  }

  /// The plan code of a managed period, or null.
  String? managedPlanCode(SubscriptionView? view) => switch (view?.kind) {
    SubscriptionViewKind.active ||
    SubscriptionViewKind.cancelled => view!.planCode,
    _ => null,
  };

  /// Everything this dialog says has to match what ECPay actually does. It
  /// cannot amend an agreement and cannot un-cancel one, so there is no
  /// 「期末生效」 and no 「本次不會扣款」 -- both were true of the provider
  /// this screen was first drafted against, and neither is true here.
  Future<void> _confirmResume() async {
    final endsAt = _entitlementEndsAt;
    final amount = _selectedAmount;
    final go = await showSpiritDialog<bool>(
      context: context,
      title: '恢復自動續訂？',
      builder: (context) => Text(
        '${endsAt == null ? '' : '原訂閱權益可使用至 ${formatTaiwanDate(endsAt)}，這些天數不會損失。'}'
        '綠界無法重啟已取消的合約，所以確認後會前往綠界重新刷卡，'
        '${amount == null ? '' : '本次就會扣款 NT\$${formatNumber(amount)}，'}'
        '新的訂閱期間接在上述日期之後開始，之後${_selected.renewalLabel ?? ''}自動續訂。',
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(height: SpiritText.leadingRelaxed),
      ),
      actions: (dialogContext) => [
        SpiritButton(
          label: '暫不變更',
          variant: SpiritButtonVariant.secondary,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        SpiritButton(
          label: '前往付款',
          onPressed: amount == null
              ? null
              : () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    );
    if (go == true) await _startCheckout();
  }
}

/// The current state, above the plans.
class _CurrentSummary extends StatelessWidget {
  const _CurrentSummary({required this.view});

  final SubscriptionView view;

  @override
  Widget build(BuildContext context) {
    final plan = getSubscriptionPlan(view.planCode);
    final (badge, tone, lines) = switch (view.kind) {
      SubscriptionViewKind.active => (
        '訂閱中',
        SpiritBadgeTone.complete,
        [
          '目前使用：${plan?.name ?? view.planCode ?? '—'}',
          // nextChargeAt, never entitlementEndsAt: the latter carries the
          // renewal grace, so it is three days past any charge.
          view.nextChargeAt == null
              ? '可使用至 ${formatTaiwanDate(view.entitlementEndsAt)}'
              : '下次扣款日：${formatTaiwanDate(view.nextChargeAt)}',
        ],
      ),
      SubscriptionViewKind.cancelled => (
        '已取消續訂',
        SpiritBadgeTone.neutral,
        [
          '目前使用：${plan?.name ?? view.planCode ?? '—'}',
          '可使用至 ${formatTaiwanDate(view.entitlementEndsAt)}，不會再自動扣款。',
        ],
      ),
      SubscriptionViewKind.paymentFailed => (
        '付款需要處理',
        SpiritBadgeTone.danger,
        ['請至個人資料頁查看目前訂閱狀態。'],
      ),
      _ => (null, SpiritBadgeTone.neutral, <String>[]),
    };

    if (badge == null) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(SpiritSpace.x4),
      decoration: BoxDecoration(
        color: SpiritColors.cream,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        border: Border.all(color: SpiritColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x2,
        children: [
          SpiritBadge(badge, tone: tone),
          for (final line in lines)
            Text(
              line,
              style: const TextStyle(
                fontSize: SpiritText.small,
                fontWeight: FontWeight.w600,
                height: SpiritText.leadingRelaxed,
                color: SpiritColors.ink,
              ),
            ),
        ],
      ),
    );
  }
}

class _ChoiceBlock extends StatelessWidget {
  const _ChoiceBlock({required this.heading, required this.children});

  final String heading;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: SpiritSpace.x3,
    children: [
      Text(heading, style: Theme.of(context).textTheme.titleMedium),
      // One radio group, announced as one: the heading is the group's name,
      // the way the web's `aria-labelledby` makes it.
      Semantics(
        container: true,
        label: heading,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: SpiritSpace.x2,
          children: children,
        ),
      ),
    ],
  );
}

/// One plan, as a radio row.
class _PlanOption extends StatelessWidget {
  const _PlanOption({
    required this.plan,
    required this.amount,
    required this.amountsFailed,
    required this.selected,
    required this.isCurrent,
    required this.blocked,
    required this.enabled,
    required this.onSelect,
  });

  final SubscriptionPlan plan;
  final int? amount;
  final bool amountsFailed;
  final bool selected;
  final bool isCurrent;
  final bool blocked;
  final bool enabled;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final usable = enabled && !blocked;
    return Opacity(
      opacity: usable ? 1 : 0.55,
      child: _OptionShell(
        selected: selected,
        onSelect: usable ? onSelect : null,
        semanticLabel: plan.name,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x1,
          children: [
            Row(
              spacing: SpiritSpace.x2,
              children: [
                Text(
                  plan.name,
                  style: const TextStyle(
                    fontSize: SpiritText.body,
                    fontWeight: FontWeight.w700,
                    color: SpiritColors.ink,
                  ),
                ),
                if (isCurrent)
                  const SpiritBadge('目前方案', tone: SpiritBadgeTone.growth),
                if (plan.recommended)
                  const SpiritBadge('推薦', tone: SpiritBadgeTone.complete),
              ],
            ),
            // The price comes from the API, never from a constant here:
            // this number has to be the one the server signs into the ECPay
            // order. Until it arrives the plan is shown without a price
            // rather than with a guess.
            if (amount != null)
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    'NT\$${formatNumber(amount!)}',
                    style: const TextStyle(
                      fontSize: SpiritText.subtitle,
                      fontWeight: FontWeight.w700,
                      color: SpiritColors.forest,
                    ),
                  ),
                  Text(
                    '／${plan.periodLabel}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              )
            else
              Text(
                amountsFailed ? '價格暫時無法顯示' : '讀取價格…',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            Text(plan.note, style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

class _MethodOption extends StatelessWidget {
  const _MethodOption({
    required this.method,
    required this.selected,
    required this.enabled,
    required this.onSelect,
  });

  final DayPassPaymentMethod method;
  final bool selected;
  final bool enabled;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: enabled ? 1 : 0.55,
    child: _OptionShell(
      selected: selected,
      onSelect: enabled ? onSelect : null,
      semanticLabel: method.label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Text(
            method.label,
            style: const TextStyle(
              fontSize: SpiritText.small,
              fontWeight: FontWeight.w700,
              color: SpiritColors.ink,
            ),
          ),
          Text(method.note, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    ),
  );
}

/// The frame a plan or a payment method shares: a radio dot and a card that
/// is itself the hit target.
class _OptionShell extends StatelessWidget {
  const _OptionShell({
    required this.selected,
    required this.onSelect,
    required this.semanticLabel,
    required this.child,
  });

  final bool selected;
  final VoidCallback? onSelect;
  final String semanticLabel;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    label: semanticLabel,
    child: SpiritCard(
      onTap: onSelect,
      color: selected ? SpiritColors.cream : SpiritColors.paper,
      padding: const EdgeInsets.all(SpiritSpace.x4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x3,
        children: [
          Icon(
            selected ? Icons.radio_button_checked : Icons.radio_button_off,
            size: SpiritSizes.iconMd,
            color: selected ? SpiritColors.teal : SpiritColors.disabled,
          ),
          Expanded(child: child),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// 從練習紀錄找到下一步
// ---------------------------------------------------------------------------

class _AnalysisSection extends StatelessWidget {
  const _AnalysisSection();

  static const _features = <(String, String, IconData, Color)>[
    ('進步曲線', '查看整體、各科與各觀念的熟練度如何隨時間改變。', Icons.trending_up, SpiritColors.leaf),
    (
      '遺忘風險提示',
      '找出可能逐漸遺忘的觀念，並依優先程度安排複習。',
      Icons.psychology_outlined,
      SpiritColors.teal,
    ),
    (
      '答題速度分析',
      '比較各科答題速度與平台中位數，理解自己的作答節奏。',
      Icons.speed_outlined,
      SpiritColors.goldInk,
    ),
    (
      '錯題筆記',
      '在錯題本的每一題寫下自己錯在哪裡，下次複習時先看自己的提醒。',
      Icons.edit_note,
      // `.analysisIconClay` is `--color-badge-type-text`, the same slate
      // green the question-type chip uses.
      SpiritColors.badgeTypeText,
    ),
  ];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: SpiritSpace.x4,
    children: [
      const SectionHeading(title: '從練習紀錄找到下一步'),
      for (final (title, description, icon, color) in _features)
        SpiritCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x3,
            children: [
              Icon(icon, size: SpiritSizes.iconLg, color: color),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: SpiritSpace.x1,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    Text(
                      description,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        height: SpiritText.leadingRelaxed,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

// ---------------------------------------------------------------------------
// 培養專屬於訂閱方案的精靈
// ---------------------------------------------------------------------------

class _SpiritSection extends StatelessWidget {
  const _SpiritSection({required this.bonusPercent, required this.failed});

  /// Null until `GET /api/info/growth` has answered, or for ever if it
  /// failed -- see [_SubscriptionPageState._loadBonus].
  final int? bonusPercent;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final bonus = bonusPercent;
    final body = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed);

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x4,
        children: [
          const SectionHeading(title: '培養專屬於訂閱方案的精靈'),
          Text(
            '訂閱期間可在蛋商店取得限定的蛋。'
            '培養完成後，可依正式規則選擇希望支持的公益類別。',
            style: body,
          ),
          for (final line in const [
            '訂閱限定的精靈與成長階段',
            '不預先綁定單一公益類別',
            '完成培養後選擇支持方向',
          ])
            Row(
              spacing: SpiritSpace.x2,
              children: [
                const Icon(
                  Icons.check,
                  size: SpiritSizes.iconMd,
                  color: SpiritColors.leaf,
                ),
                Expanded(
                  child: Text(
                    line,
                    style: const TextStyle(
                      fontSize: SpiritText.small,
                      color: SpiritColors.ink,
                    ),
                  ),
                ),
              ],
            ),
          const RemoteImage(
            path: '/illustrations/subscription/vip-egg.webp',
            semanticLabel: '金色緞帶與星光圍繞的訂閱限定精靈蛋',
          ),
          // The rate comes from the API, never from a constant here, for the
          // same reason the prices above do. The worked example is derived
          // from the same rate rather than written out beside it.
          Container(
            padding: const EdgeInsets.all(SpiritSpace.x4),
            decoration: BoxDecoration(
              color: SpiritColors.goldSoft,
              borderRadius: BorderRadius.circular(SpiritRadius.control),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpiritSpace.x3,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: SpiritSpace.x1,
                    children: [
                      Text(
                        bonus == null
                            ? (failed ? '加成幅度暫時無法顯示' : '讀取加成幅度…')
                            : '投入積分時，額外獲得 $bonus% XP',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        bonus == null
                            ? '加成不影響題目分數或學習統計。'
                            : '例如投入 100 積分，精靈可獲得 '
                                  '${formatNumber(investmentXp(100, bonus))} XP。'
                                  '加成不影響題目分數或學習統計。',
                        style: body,
                      ),
                    ],
                  ),
                ),
                Text(
                  bonus == null ? '—' : '+$bonus%',
                  style: const TextStyle(
                    fontSize: SpiritText.title,
                    fontWeight: FontWeight.w800,
                    color: SpiritColors.goldInk,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 關於訂閱方案
// ---------------------------------------------------------------------------

/// The FAQ.
///
/// Takes the rate rather than writing it down. The XP-bonus entry both asks
/// about the rate and answers with a worked example, so it was two more
/// places a number could advertise something the server does not grant. It
/// is dropped entirely until the rate arrives: a question about a rate reads
/// as nonsense with a placeholder in it, and unlike the benefit list, no
/// part of this section is what the screen is for.
class _FaqSection extends StatelessWidget {
  const _FaqSection({required this.bonusPercent});

  final int? bonusPercent;

  static List<(String, String)> _faqs(int? bonusPercent) => [
    (
      '訂閱後何時可以使用進階分析？',
      '刷卡完成、收到綠界的付款結果後就會開通，通常是幾秒內。'
          '若畫面尚未更新，重新整理即可。',
    ),
    (
      '可以用什麼方式付款？',
      '月繳訂閱只支援信用卡：自動續訂是透過綠界的信用卡定期定額，'
          '刷一次卡之後由綠界按週期扣款，不支援銀聯卡。'
          '天數型方案另外可以用 ATM 轉帳或超商代碼付款。',
    ),
    (
      '可以同時有月繳訂閱和天數型方案嗎？',
      '不行，一次只會有一種。月繳訂閱期間無法加購天數型方案；'
          '想改用天數型，請先到個人資料頁取消自動續訂，已付費的天數不會損失，'
          '取消後購買的天數會接在到期日之後。',
    ),
    (
      '持有天數型方案期間，可以改訂月繳嗎？',
      '要等天數用完才能開始月繳訂閱。這段期間可以直接加購天數型方案，'
          '新購的天數會接在目前的到期日之後，不會浪費。',
    ),
    ('原本的學習紀錄會保留嗎？', '會，訂閱不會影響既有的練習紀錄與學習資料。'),
    ('如何取消訂閱？', '到個人資料頁點「取消續訂」即可。取消後不再扣款，但已付費的這一期仍可使用到期末。'),
    (
      '取消後想再訂閱呢？',
      '可以隨時恢復自動續訂。綠界無法重啟已取消的合約，所以會是一份全新的訂閱，'
          '需要重新刷卡且當下就會扣款；新的訂閱期間會接在原本已付費的期間之後開始，'
          '不會浪費你已付的天數。',
    ),
    (
      '中途換方案會怎麼計費？',
      '會立即停止原本的自動續訂、重新刷卡，新方案當下就扣款；'
          '新的訂閱期間一樣接在目前期間結束後才開始。',
    ),
    if (bonusPercent != null)
      (
        '$bonusPercent% XP 加成如何計算？',
        '例如投入 100 積分，訂閱期間精靈可獲得 '
            '${formatNumber(investmentXp(100, bonusPercent))} XP。',
      ),
    ('公益類別可以更改嗎？', '限定精靈完成培養後的公益選擇規則仍待確認。'),
  ];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: SpiritSpace.x3,
    children: [
      const SectionHeading(title: '關於訂閱方案'),
      // The same rate the section above states, so the two cannot differ,
      // and a missing one simply drops the one entry that needs it.
      for (final (question, answer) in _faqs(bonusPercent))
        SpiritCard(
          padding: EdgeInsets.zero,
          child: Theme(
            // The divider the expansion tile draws by default would be a
            // second border inside the card's own.
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              title: Text(
                question,
                style: const TextStyle(
                  fontSize: SpiritText.small,
                  fontWeight: FontWeight.w600,
                  color: SpiritColors.ink,
                ),
              ),
              iconColor: SpiritColors.muted,
              collapsedIconColor: SpiritColors.muted,
              childrenPadding: const EdgeInsets.fromLTRB(
                SpiritSpace.x4,
                0,
                SpiritSpace.x4,
                SpiritSpace.x4,
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    answer,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      height: SpiritText.leadingRelaxed,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}
