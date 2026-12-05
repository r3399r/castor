import 'package:castor_mobile/api/generated/models.dart';
import 'package:castor_mobile/core/subscription.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/subscription.test.ts`.
///
/// Each case here is a bug that shipped once: telling a day-pass buyer their
/// one-off purchase renews every month, printing the renewal-grace date as
/// the billing date, and offering a cancel button that reported success
/// while stopping nothing.

SubscriptionStatus status({
  bool active = false,
  String? plan,
  String? expiresAt,
  bool entitled = false,
  bool autoRenew = false,
  String? nextChargeAt,
}) => SubscriptionStatus(
  active: active,
  plan: plan,
  expiresAt: expiresAt,
  entitled: entitled,
  autoRenew: autoRenew,
  nextChargeAt: nextChargeAt,
);

SubscriptionHistoryItem period({
  required String plan,
  required String historyStatus,
  required String end,
}) => SubscriptionHistoryItem(
  id: 1,
  plan: plan,
  status: historyStatus,
  currentPeriodStart: '2026-01-01T00:00:00Z',
  currentPeriodEnd: end,
);

String inDays(int days) =>
    DateTime.now().toUtc().add(Duration(days: days)).toIso8601String();

void main() {
  group('getSubscriptionPlan', () {
    test('finds each plan on sale', () {
      expect(
        getSubscriptionPlan('monthly')?.kind,
        SubscriptionPlanKind.recurring,
      );
      expect(getSubscriptionPlan('days30')?.kind, SubscriptionPlanKind.dayPass);
      expect(getSubscriptionPlan('days90')?.kind, SubscriptionPlanKind.dayPass);
      expect(
        getSubscriptionPlan('days365')?.kind,
        SubscriptionPlanKind.dayPass,
      );
    });

    test('answers null for a code no longer sold', () {
      // `annual` was retired on 2026-11-10 but can still appear in a stored
      // period, so every caller has to tolerate null rather than assume a
      // plan exists for whatever the server says.
      expect(getSubscriptionPlan('annual'), isNull);
      expect(getSubscriptionPlan(null), isNull);
    });
  });

  group('isDayPassPlanCode', () {
    test('is true only for the passes', () {
      expect(isDayPassPlanCode('days30'), isTrue);
      expect(isDayPassPlanCode('monthly'), isFalse);
    });

    test('treats an unknown code as not a pass', () {
      // Treating it as one would promise 「不會自動續訂」 about an agreement
      // this build cannot see.
      expect(isDayPassPlanCode('annual'), isFalse);
      expect(isDayPassPlanCode(null), isFalse);
    });
  });

  group('formatPlanPrice', () {
    final monthly = getSubscriptionPlan('monthly')!;

    test('quotes the price per period', () {
      expect(formatPlanPrice(monthly, 179), 'NT\$179／月');
    });

    test('shows the period alone while the price is unknown', () {
      // Never a plausible fallback: the amount is signed into the payment
      // order server-side, so a guess here advertises one number and charges
      // another.
      expect(formatPlanPrice(monthly, null), '／月');
    });
  });

  group('planAmounts', () {
    test('keys the served prices by plan code', () {
      final amounts = planAmounts(const [
        RecurringPlanInfo(
          code: 'monthly',
          amount: 179,
          kind: 'recurring',
          periodType: 'M',
          frequency: 1,
        ),
        DayPassPlanInfo(
          code: 'days90',
          amount: 549,
          days: 90,
          kind: 'day_pass',
        ),
      ]);
      expect(amounts, {'monthly': 179, 'days90': 549});
    });

    test('answers null for an empty list rather than 「every price is 0」', () {
      // An empty map would read as 「all prices are unknown」 for ever, which
      // the screens show as a permanent loading state.
      expect(planAmounts(const []), isNull);
    });
  });

  group('planDays', () {
    const plans = [
      RecurringPlanInfo(
        code: 'monthly',
        amount: 179,
        kind: 'recurring',
        periodType: 'M',
        frequency: 1,
      ),
      DayPassPlanInfo(code: 'days90', amount: 549, days: 90, kind: 'day_pass'),
    ];

    test('reads the day count from the server', () {
      expect(planDays(plans, 'days90'), 90);
    });

    test('has none for a recurring plan or an unknown code', () {
      // `days30` is a code, not a promise: the day count lives beside the
      // price on the server.
      expect(planDays(plans, 'monthly'), isNull);
      expect(planDays(plans, 'days30'), isNull);
    });
  });

  group('deriveSubscriptionView', () {
    test(
      'calls a live recurring agreement active and carries the charge date',
      () {
        final view = deriveSubscriptionView(
          status(
            active: true,
            plan: 'monthly',
            expiresAt: inDays(30),
            entitled: true,
            autoRenew: true,
            nextChargeAt: inDays(27),
          ),
          const [],
        );
        expect(view.kind, SubscriptionViewKind.active);
        expect(view.planCode, 'monthly');
        // The grace is the server's number: `expiresAt` has three days of it
        // in, so printing that as 下一次扣款日 was three days late on every
        // plan.
        expect(view.nextChargeAt, isNot(view.entitlementEndsAt));
        expect(view.entitlementActive, isTrue);
      },
    );

    test('calls paid days with nothing renewing them unmanaged', () {
      final view = deriveSubscriptionView(
        status(
          active: true,
          plan: 'days90',
          expiresAt: inDays(80),
          entitled: true,
        ),
        const [],
      );
      expect(view.kind, SubscriptionViewKind.unmanaged);
      // Nothing is scheduled, so there is no date to print as one.
      expect(view.nextChargeAt, isNull);
      expect(view.entitlementActive, isTrue);
    });

    test('is free for an account with no history at all', () {
      final view = deriveSubscriptionView(status(), const []);
      expect(view.kind, SubscriptionViewKind.free);
      expect(view.entitlementActive, isFalse);
    });

    test('keeps access for a cancelled agreement inside its paid period', () {
      final view = deriveSubscriptionView(status(), [
        period(plan: 'monthly', historyStatus: 'cancelled', end: inDays(12)),
      ]);
      expect(view.kind, SubscriptionViewKind.cancelled);
      expect(view.entitlementActive, isTrue);
    });

    test('calls a cancelled day pass unmanaged, not cancelled', () {
      // A pass has no renewal to have cancelled, so 「已取消續訂」 would be
      // nonsense even though the row genuinely says cancelled.
      final view = deriveSubscriptionView(status(), [
        period(plan: 'days30', historyStatus: 'cancelled', end: inDays(12)),
      ]);
      expect(view.kind, SubscriptionViewKind.unmanaged);
    });

    test('is expired once the cancelled period has run out', () {
      final view = deriveSubscriptionView(status(), [
        period(plan: 'monthly', historyStatus: 'cancelled', end: inDays(-1)),
      ]);
      expect(view.kind, SubscriptionViewKind.expired);
      expect(view.entitlementActive, isFalse);
    });

    test('reports a failed renewal as its own state', () {
      final view = deriveSubscriptionView(status(), [
        period(plan: 'monthly', historyStatus: 'past_due', end: inDays(3)),
      ]);
      expect(view.kind, SubscriptionViewKind.paymentFailed);
    });
  });

  group('planOffer', () {
    final monthly = getSubscriptionPlan('monthly')!;
    final pass = getSubscriptionPlan('days90')!;
    final otherPass = getSubscriptionPlan('days30')!;

    test('sells anything to a free account', () {
      const free = SubscriptionView(kind: SubscriptionViewKind.free);
      expect(planOffer(free, monthly).action, PlanOfferAction.buy);
      expect(planOffer(free, pass).action, PlanOfferAction.buy);
    });

    test('refuses a pass while a card is still being charged', () {
      // Paid days and a recurring agreement can coexist in the database, but
      // not in a user's head: the plan name, the charge date and the expiry
      // date all stop agreeing. `POST /api/payment/checkout` answers
      // CANCEL_AUTORENEW_FIRST for the same case.
      const active = SubscriptionView(
        kind: SubscriptionViewKind.active,
        planCode: 'monthly',
      );
      expect(planOffer(active, pass).allowed, isFalse);
      expect(planOffer(active, pass).refusal, PlanOfferRefusal.autoRenewLive);
    });

    test('has nothing to sell a live subscriber', () {
      const active = SubscriptionView(
        kind: SubscriptionViewKind.active,
        planCode: 'monthly',
      );
      expect(planOffer(active, monthly).refusal, PlanOfferRefusal.entitled);
    });

    test(
      'offers resuming the very plan whose paid period is still running',
      () {
        // The one entitled case allowed: it adds no second kind of access, it
        // restores the one already there. Without it, someone who cancelled
        // this morning would have to wait out the month to change their mind.
        const cancelled = SubscriptionView(
          kind: SubscriptionViewKind.cancelled,
          planCode: 'monthly',
        );
        expect(planOffer(cancelled, monthly).action, PlanOfferAction.resume);
      },
    );

    test('refuses a different recurring plan during a cancelled period', () {
      const cancelled = SubscriptionView(
        kind: SubscriptionViewKind.cancelled,
        planCode: 'annual',
      );
      expect(planOffer(cancelled, monthly).refusal, PlanOfferRefusal.entitled);
    });

    test('sells a pass to someone whose days are running out unmanaged', () {
      const unmanaged = SubscriptionView(
        kind: SubscriptionViewKind.unmanaged,
        planCode: 'days90',
      );
      expect(planOffer(unmanaged, pass).action, PlanOfferAction.buy);
      expect(planOffer(unmanaged, otherPass).action, PlanOfferAction.buy);
    });

    test('sells nothing at all while a renewal has failed', () {
      // That state is its own screen: it offers retrying or cancelling, and
      // buying something else on top would make the mess worse.
      const failed = SubscriptionView(kind: SubscriptionViewKind.paymentFailed);
      expect(
        planOffer(failed, monthly).refusal,
        PlanOfferRefusal.paymentFailed,
      );
      expect(planOffer(failed, pass).refusal, PlanOfferRefusal.paymentFailed);
    });
  });
}
