/// Plans, and the state a user's subscription is in.
///
/// Ported from `webapp/lib/subscription.ts`. Every comment that explains why
/// a distinction exists is kept, because each of them is a bug that was
/// shipped once: telling a day-pass buyer their one-off purchase renews
/// every month, printing the renewal-grace date as the billing date, and
/// offering a cancel button that reported success while stopping nothing.
library;

import '../api/generated/models.dart';
import 'number_format.dart';

/// How a plan is presented. Deliberately holds no price.
///
/// The amount is signed into the payment order server-side, so a constant
/// here could show one number and charge another. Prices come from
/// `GET /api/info/plans`, and a plan whose amount has not loaded is shown
/// without one rather than with a guess.
///
/// [kind] is the fork that matters, and not only cosmetically:
///
///   * `recurring` -- ECPay's 信用卡定期定額. Credit card only, by their
///     product, and it keeps charging until cancelled.
///   * `dayPass` -- one payment for a fixed number of days. Payable by ATM
///     or at a convenience store, which is the whole point: a student
///     without a credit card cannot buy the recurring plan at all.
///
/// `annual` was retired on 2026-11-10 and replaced by the 365-day pass. The
/// code may still appear in a stored period, so anything rendering a
/// historical plan has to tolerate an unknown code -- see
/// [getSubscriptionPlan] returning null.
enum SubscriptionPlanKind { recurring, dayPass }

class SubscriptionPlan {
  const SubscriptionPlan({
    required this.code,
    required this.kind,
    required this.name,
    required this.periodLabel,
    required this.note,
    this.renewalLabel,
    this.recommended = false,
  });

  final String code;
  final SubscriptionPlanKind kind;
  final String name;

  /// The unit a price is quoted in: `NT$179／月`, `NT$549／90 天`.
  final String periodLabel;

  /// How the renewal reads in a sentence: 「將每月自動續訂」.
  final String? renewalLabel;
  final String note;
  final bool recommended;
}

const subscriptionPlans = <SubscriptionPlan>[
  SubscriptionPlan(
    code: 'monthly',
    kind: SubscriptionPlanKind.recurring,
    name: '月繳訂閱',
    periodLabel: '月',
    renewalLabel: '每月',
    note: '自動續訂，可隨時取消',
  ),
  SubscriptionPlan(
    code: 'days30',
    kind: SubscriptionPlanKind.dayPass,
    name: '30 天',
    periodLabel: '30 天',
    note: '不自動續訂，可用超商或 ATM 付款',
  ),
  SubscriptionPlan(
    code: 'days90',
    kind: SubscriptionPlanKind.dayPass,
    name: '90 天',
    periodLabel: '90 天',
    note: '不自動續訂，可用超商或 ATM 付款',
    recommended: true,
  ),
  SubscriptionPlan(
    code: 'days365',
    kind: SubscriptionPlanKind.dayPass,
    name: '365 天',
    periodLabel: '365 天',
    note: '不自動續訂，每天最便宜',
  ),
];

SubscriptionPlan? getSubscriptionPlan(String? code) {
  for (final plan in subscriptionPlans) {
    if (plan.code == code) return plan;
  }
  return null;
}

/// `NT$179／月`, or just the period when the price is not known yet.
String formatPlanPrice(SubscriptionPlan plan, int? amount) {
  if (amount == null) return '／${plan.periodLabel}';
  return 'NT\$${formatNumber(amount)}／${plan.periodLabel}';
}

/// The authoritative price per plan, keyed by plan code.
///
/// This app holds no price constants: the amount shown has to be the amount
/// the server signs into the payment order, or the screen advertises one
/// number and the card is charged another. So null means **not known yet**,
/// and a caller must render no price and offer no purchase while it is null
/// -- never fall back to something plausible.
///
/// Ported from `webapp/hooks/usePlanAmounts.ts`, including its check of the
/// shape: a 2xx is no guarantee, and a malformed price is worse than no
/// price. Here the generated model has already rejected a plan without a
/// numeric `amount`, so the one thing left to check is that the list is not
/// empty -- an empty list would otherwise read as "all prices are unknown"
/// for ever, which the screens show as a permanent loading state.
Map<String, int>? planAmounts(List<GetApiInfoPlansResponse> plans) {
  if (plans.isEmpty) return null;
  return {
    for (final plan in plans)
      switch (plan) {
        RecurringPlanInfo(code: final code) => code,
        DayPassPlanInfo(code: final code) => code,
      }: switch (plan) {
        RecurringPlanInfo(amount: final amount) => amount,
        DayPassPlanInfo(amount: final amount) => amount,
      },
  };
}

/// How many days a day pass grants, for the plan list's 「每天 NT$x」 line.
///
/// Only the server knows: `days30` is a code, not a promise, and the day
/// count lives beside the price in `subscriptionPlan.ts`.
int? planDays(List<GetApiInfoPlansResponse> plans, String code) {
  for (final plan in plans) {
    if (plan case DayPassPlanInfo(
      code: final c,
      days: final days,
    ) when c == code) {
      return days;
    }
  }
  return null;
}

/// Whether a stored plan code is a day pass.
///
/// One definition, because two screens branch on it and they must not
/// disagree. An unknown code -- `annual`, retired on 2026-11-10, or anything
/// a future release adds -- is not a pass: treating it as one would promise
/// 「不會自動續訂」 about an agreement we cannot see.
bool isDayPassPlanCode(String? code) =>
    getSubscriptionPlan(code)?.kind == SubscriptionPlanKind.dayPass;

/// The payment methods a day pass accepts, as the picker shows them.
///
/// Sent to the backend as a fixed `ChoosePayment` rather than letting ECPay
/// offer everything: the expiry parameter differs per method, and
/// `StoreExpireDate` means minutes for a store code but days for a barcode,
/// so the order cannot be built correctly until the method is known.
class DayPassPaymentMethod {
  const DayPassPaymentMethod(this.value, this.label, this.note);

  final String value;
  final String label;
  final String note;
}

const dayPassPaymentMethods = <DayPassPaymentMethod>[
  DayPassPaymentMethod('Credit', '信用卡', '立即開通'),
  DayPassPaymentMethod('ATM', 'ATM 轉帳', '取得虛擬帳號，7 天內轉帳'),
  DayPassPaymentMethod('CVS', '超商代碼', '取得代碼，到超商櫃台繳費'),
  DayPassPaymentMethod('BARCODE', '超商條碼', '取得條碼，到超商櫃台繳費'),
];

/// The state a user's subscription is in.
///
/// **There is no `scheduledChange`.** ECPay cannot amend a recurring
/// agreement, and cancelling one is irreversible, so "change plan at the end
/// of the period" is not a state the payment provider can be in. Changing
/// plan opens a new agreement that charges immediately, and the days already
/// paid for are credited by starting the new period where the old one ended
/// -- which shows up here as a plain [SubscriptionViewKind.active] period
/// with a later start date, not as a pending change.
enum SubscriptionViewKind {
  free,

  /// Paid access *and* a live agreement: something will charge again unless
  /// it is cancelled. The only state where a cancel button has anything to
  /// cancel.
  active,

  /// Paid access with nothing behind it to renew -- a day pass, or a period
  /// granted by hand. Distinguished from [active] by `autoRenew` and not by
  /// the plan code, because the two can disagree: for the hours between
  /// buying a pass as a subscriber and housekeep cancelling the superseded
  /// agreement, the current plan is a pass while the card is still going to
  /// be charged.
  unmanaged,

  /// Cancelled, but the paid period has not run out yet.
  cancelled,
  expired,
  paymentFailed,
}

class SubscriptionView {
  const SubscriptionView({
    required this.kind,
    this.planCode,
    this.entitlementEndsAt,
    this.nextChargeAt,
    this.previousExpired = false,
  });

  final SubscriptionViewKind kind;
  final String? planCode;
  final String? entitlementEndsAt;

  /// The only date that may be shown as a billing date, and a separate field
  /// because it is not derivable: `entitlementEndsAt` has the server's
  /// three-day renewal grace in it, so a screen that printed that as
  /// 「下一次扣款日」 was three days late on every plan. Null when the
  /// server has no date to give -- the hours between buying a pass as a
  /// subscriber and housekeep cancelling the agreement, where the period on
  /// file is the pass.
  final String? nextChargeAt;

  final bool previousExpired;

  /// Whether the viewer has paid access right now, whatever is behind it.
  bool get entitlementActive =>
      kind == SubscriptionViewKind.active ||
      kind == SubscriptionViewKind.unmanaged ||
      kind == SubscriptionViewKind.cancelled;
}

/// Keeps entitlement and billing state separate. A cancelled period retains
/// access until its current period ends even though auto-renew is no longer
/// on.
SubscriptionView deriveSubscriptionView(
  SubscriptionStatus current,
  List<SubscriptionHistoryItem> history,
) {
  if (current.active && current.plan != null && current.expiresAt != null) {
    // The split this whole type exists for: having access and being charged
    // again are different facts, and only the server knows the second one.
    // Reading `active` as both told day-pass buyers their one-off purchase
    // renewed every month, and offered them a cancel button that reported
    // success while stopping nothing.
    return current.autoRenew
        ? SubscriptionView(
            kind: SubscriptionViewKind.active,
            planCode: current.plan,
            entitlementEndsAt: current.expiresAt,
            // Passed through rather than computed: the grace is the
            // server's number, and a second copy of it here is the kind of
            // duplicate constant that drifts.
            nextChargeAt: current.nextChargeAt,
          )
        : SubscriptionView(
            kind: SubscriptionViewKind.unmanaged,
            planCode: current.plan,
            entitlementEndsAt: current.expiresAt,
          );
  }

  if (history.isEmpty) {
    return const SubscriptionView(
      kind: SubscriptionViewKind.free,
      previousExpired: false,
    );
  }
  final latest = history.first;

  // Nothing writes 'past_due' yet: a declined renewal leaves the period
  // alone and lets it lapse, because the user has paid for the days they are
  // in and ECPay retries before giving up. The branch stays because the
  // column documents the status, and dunning is a product decision rather
  // than a missing line of code.
  if (latest.status == 'past_due') {
    return SubscriptionView(
      kind: SubscriptionViewKind.paymentFailed,
      planCode: latest.plan,
    );
  }

  final periodEnd = DateTime.tryParse(latest.currentPeriodEnd);
  if (latest.status == 'cancelled' &&
      periodEnd != null &&
      periodEnd.isAfter(DateTime.now())) {
    // A pass has no renewal to have cancelled, so 「已取消續訂」 would be
    // nonsense even though the row genuinely says cancelled: that is what
    // pressing the old cancel button did to a day pass, and it is also what
    // buying one as a subscriber leaves behind. Either way the honest
    // reading is "paid days, nothing renewing".
    return isDayPassPlanCode(latest.plan)
        ? SubscriptionView(
            kind: SubscriptionViewKind.unmanaged,
            planCode: latest.plan,
            entitlementEndsAt: latest.currentPeriodEnd,
          )
        : SubscriptionView(
            kind: SubscriptionViewKind.cancelled,
            planCode: latest.plan,
            entitlementEndsAt: latest.currentPeriodEnd,
          );
  }

  return SubscriptionView(
    kind: SubscriptionViewKind.expired,
    planCode: latest.plan,
  );
}

/// Why a plan cannot be bought right now.
enum PlanOfferRefusal { autoRenewLive, entitled, paymentFailed }

/// What pressing a plan's button would do.
enum PlanOfferAction { buy, resume }

/// Whether a plan can be bought right now, and as what.
///
/// One kind of paid access at a time: paid days and a recurring agreement
/// can coexist in the database perfectly well -- the period queues behind
/// the furthest-out end -- but not in a user's head, where the plan name,
/// the charge date and the expiry date all stop agreeing.
///
/// [PlanOfferAction.resume] is the one entitled case allowed: restarting the
/// very plan whose paid period is still running, with nothing renewing it.
/// It adds no second kind of access, it restores the one already there, and
/// without it someone who cancelled this morning would have to wait out the
/// month before changing their mind.
///
/// This is the same rule `POST /api/payment/checkout` enforces (its
/// `CANCEL_AUTORENEW_FIRST` and `ALREADY_ENTITLED` codes). The server is the
/// one that counts -- it is what stops a crafted POST from being charged --
/// so this exists to keep the screen from offering a button the server would
/// refuse, not as the gate.
///
/// `pendingDayPass` has no case here: the screen would need the purchase
/// list to know about an unpaid slip, which is a request it does not
/// otherwise make, and the server answers `PENDING_DAY_PASS` for a situation
/// most users will never be in.
class PlanOffer {
  const PlanOffer.allow(this.action) : refusal = null;
  const PlanOffer.refuse(this.refusal) : action = null;

  final PlanOfferAction? action;
  final PlanOfferRefusal? refusal;

  bool get allowed => action != null;
}

PlanOffer planOffer(SubscriptionView view, SubscriptionPlan plan) {
  // A failed renewal is its own screen: it offers retrying or cancelling,
  // and buying something else on top would make the mess worse rather than
  // resolve it.
  if (view.kind == SubscriptionViewKind.paymentFailed) {
    return const PlanOffer.refuse(PlanOfferRefusal.paymentFailed);
  }

  if (plan.kind == SubscriptionPlanKind.dayPass) {
    return view.kind == SubscriptionViewKind.active
        ? const PlanOffer.refuse(PlanOfferRefusal.autoRenewLive)
        : const PlanOffer.allow(PlanOfferAction.buy);
  }

  // Recurring. `active` is the plan renewing itself, so there is nothing to
  // buy; `cancelled` and `unmanaged` are paid days with nothing behind them,
  // where only resuming the same plan is offered.
  if (view.kind == SubscriptionViewKind.active) {
    return const PlanOffer.refuse(PlanOfferRefusal.entitled);
  }
  if (view.kind == SubscriptionViewKind.cancelled ||
      view.kind == SubscriptionViewKind.unmanaged) {
    return view.planCode == plan.code
        ? const PlanOffer.allow(PlanOfferAction.resume)
        : const PlanOffer.refuse(PlanOfferRefusal.entitled);
  }

  return const PlanOffer.allow(PlanOfferAction.buy);
}
