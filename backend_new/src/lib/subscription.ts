import { and, desc, eq, gt, inArray } from 'drizzle-orm';
import { userSubscriptionTable } from 'src/db/schema';
import { isBetaMode } from 'src/lib/beta';
import {
  DayPassPlan,
  RENEWAL_GRACE_MS,
  RecurringPlan,
  dayPassEnd,
  findPlan,
  nominalPeriodEnd,
} from 'src/lib/subscriptionPlan';
import { TransactionEnv } from 'src/middleware/transaction';

type Db = TransactionEnv['Variables']['db'];

export const SUBSCRIPTION_STATUS_ACTIVE = 'active';
export const SUBSCRIPTION_STATUS_CANCELLED = 'cancelled';

export type ActiveSubscription = {
  plan: string;
  currentPeriodEnd: Date;
};

/**
 * The caller's live subscription, or undefined when they have none.
 *
 * Two conditions, not one: the row must still say 'active' *and* its
 * period must not have elapsed. Checking the end date as well means a
 * lapsed subscription stops granting access on its own, with no sweeper
 * job to run and nothing to go wrong if that job is ever missed -- the
 * status column only has to be corrected when a provider webhook says so,
 * and a late webhook cannot silently extend access.
 *
 * The table permits at most one active row per user (enforced by the
 * generated activeUserId column, see db/table/user_subscription.sql), so
 * there is no ordering to decide between candidates here.
 */
export const findActiveSubscription = async (
  db: Db,
  userId: number
): Promise<ActiveSubscription | undefined> => {
  const [row] = await db
    .select({
      plan: userSubscriptionTable.plan,
      currentPeriodEnd: userSubscriptionTable.currentPeriodEnd,
    })
    .from(userSubscriptionTable)
    .where(
      and(
        eq(userSubscriptionTable.userId, userId),
        eq(userSubscriptionTable.status, SUBSCRIPTION_STATUS_ACTIVE),
        gt(userSubscriptionTable.currentPeriodEnd, new Date())
      )
    )
    .limit(1);

  return row;
};

/**
 * A subscription period that still grants paid access.
 *
 * Cancelling auto-renew changes the billing state to `cancelled`, but does
 * not end the period the user has already paid for. Keep this lookup
 * separate from findActiveSubscription so status screens can still report
 * that auto-renew is off while subscriber-only features remain available
 * through currentPeriodEnd.
 */
export const findEntitledSubscription = async (
  db: Db,
  userId: number
): Promise<ActiveSubscription | undefined> => {
  const [row] = await db
    .select({
      plan: userSubscriptionTable.plan,
      currentPeriodEnd: userSubscriptionTable.currentPeriodEnd,
    })
    .from(userSubscriptionTable)
    .where(
      and(
        eq(userSubscriptionTable.userId, userId),
        inArray(userSubscriptionTable.status, [
          SUBSCRIPTION_STATUS_ACTIVE,
          SUBSCRIPTION_STATUS_CANCELLED,
        ]),
        gt(userSubscriptionTable.currentPeriodEnd, new Date())
      )
    )
    .orderBy(desc(userSubscriptionTable.createdAt))
    .limit(1);

  return row;
};

/**
 * Whether a user may use the paid features that beta mode opens.
 *
 * Phrased so that beta (see src/lib/beta.ts) is granted in one place
 * rather than by an `isBetaMode() ||` at each gate. Used by the growth
 * bonus in guardian.ts; `requireSubscription` applies the same rule but
 * keeps its own findEntitledSubscription call, because it publishes the
 * period to the request context and a boolean cannot carry it. Both
 * read isBetaMode rather than process.env, so there is one definition
 * of the flag for the two to agree on.
 *
 * **Not every paid feature.** The subscriber-only egg in store.ts asks
 * findEntitledSubscription directly, because beta deliberately does not
 * include it -- see the comment there, and the regression test that
 * pins the refusal. A new paid feature wants this function unless it
 * has that kind of reason not to.
 *
 * Returns a boolean and not the period, because beta grants access
 * with no row behind it: there is no subscription to hand back, and a
 * caller that needs the plan or the expiry date needs
 * findEntitledSubscription and has to cope with it being absent.
 */
export const hasPaidAccess = async (db: Db, userId: number): Promise<boolean> => {
  if (isBetaMode()) return true;
  return (await findEntitledSubscription(db, userId)) !== undefined;
};

export type SubscriptionPeriod = {
  id: number;
  plan: string;
  status: string;
  currentPeriodStart: Date;
  currentPeriodEnd: Date;
};

/**
 * Every subscription period the user has had, newest first.
 *
 * Ordered by createdAt rather than by period start so that a correction
 * inserted after the fact still reads as the latest thing that happened,
 * which is what someone reading a history wants to see. Walks
 * idx_user_created.
 */
export const listSubscriptionHistory = async (
  db: Db,
  userId: number
): Promise<SubscriptionPeriod[]> =>
  db
    .select({
      id: userSubscriptionTable.id,
      plan: userSubscriptionTable.plan,
      status: userSubscriptionTable.status,
      currentPeriodStart: userSubscriptionTable.currentPeriodStart,
      currentPeriodEnd: userSubscriptionTable.currentPeriodEnd,
    })
    .from(userSubscriptionTable)
    .where(eq(userSubscriptionTable.userId, userId))
    .orderBy(desc(userSubscriptionTable.createdAt));

/** Default length of a period granted by hand, in days. */
export const DEFAULT_GRANT_DAYS = 30;

/**
 * The plan code a hand-granted period is stored under.
 *
 * **Deliberately absent from `PLANS`**, and that absence is the whole
 * design rather than an omission. A grant has no price, no ECPay item
 * name and no provider behind it, so an entry in the catalog -- whose
 * header calls itself "the only place a price is stated" -- would have to
 * invent all three. Being outside it is what gives four correct
 * behaviours for free:
 *
 *   - `storedEndIncludesGrace` answers false, so a period chained onto a
 *     grant starts where the grant actually ends. That was a real defect
 *     while grants were stored as `monthly`: the stored end is exactly
 *     `days` long and has no renewal grace in it, but the code said
 *     recurring, so chaining subtracted three days that were never
 *     there.
 *   - `POST /payment/checkout` answers UNKNOWN_PLAN for it, so nobody
 *     can ask to be charged for a grant.
 *   - `GET /api/info/plans` does not advertise it.
 *   - `findRecurringPlan` answers undefined, so no webhook can attach a
 *     `payment_order` to one.
 *
 * It replaced `monthly` as `setSubscription`'s default on 2026-12-11.
 * Before that a grant borrowed the monthly plan's code and inherited its
 * marketing with it: the status card read 「月繳訂閱 · NT$179／月」 to
 * somebody whose card would never be charged, and `/subscription` offered
 * them 「恢復訂閱」 -- an upgrade path that existed only because the two
 * codes were the same string, and that chained the new period three days
 * early. Nothing was migrated because there was nothing to migrate:
 * production went live with no subscription history, so no `monthly` row
 * that is really a grant exists. Should one ever turn up it came from a
 * dev database, and `provider IS NULL` is what identifies it -- a hand
 * grant writes no provider.
 *
 * The webapp needs a label for it, and gets one from its own
 * not-for-sale list -- see `notForSalePlanNames` in
 * `webapp/lib/subscription.ts`. A code neither catalog knows still
 * renders as the raw string, which is the fallback a future retirement
 * will land in.
 */
export const GRANT_PLAN_CODE = 'grant';

/**
 * Live subscriptions for a set of users, keyed by user id.
 *
 * The single-user lookup repeated per row would be one query per user on
 * a listing page; this keeps it to one for the page.
 */
export const findActiveSubscriptions = async (
  db: Db,
  userIds: number[]
): Promise<Map<number, ActiveSubscription>> => {
  if (userIds.length === 0) return new Map();

  const rows = await db
    .select({
      userId: userSubscriptionTable.userId,
      plan: userSubscriptionTable.plan,
      currentPeriodEnd: userSubscriptionTable.currentPeriodEnd,
    })
    .from(userSubscriptionTable)
    .where(
      and(
        inArray(userSubscriptionTable.userId, userIds),
        eq(userSubscriptionTable.status, SUBSCRIPTION_STATUS_ACTIVE),
        gt(userSubscriptionTable.currentPeriodEnd, new Date())
      )
    );

  return new Map(
    rows.map((r) => [r.userId, { plan: r.plan, currentPeriodEnd: r.currentPeriodEnd }])
  );
};

/**
 * Turns a user's subscription on or off, idempotently.
 *
 * Granting when one is already live is a no-op rather than a second row:
 * the table allows only one active period per user, so inserting blindly
 * would hit unique_active_subscription. Revoking marks the period
 * cancelled instead of deleting it, because the row is the history --
 * deleting would erase the fact that they ever subscribed.
 *
 * Returns the resulting state, so the caller never has to re-read to
 * find out what happened.
 *
 * The no-op is worth stating in the UI rather than only here: asking for
 * 90 days for somebody who still holds 20 changes nothing, and the
 * returned `currentPeriodEnd` is then the old one rather than the date
 * that was asked for. Extending is a different operation
 * (`extendSubscriptionByDays`) and belongs to the day pass, which is paid
 * for.
 *
 * `plan` defaults to GRANT_PLAN_CODE, not to a plan that is for sale --
 * see that constant for why the distinction is load-bearing.
 */
export const setSubscription = async (
  db: Db,
  userId: number,
  active: boolean,
  {
    plan = GRANT_PLAN_CODE,
    days = DEFAULT_GRANT_DAYS,
  }: { plan?: string; days?: number } = {}
): Promise<ActiveSubscription | undefined> => {
  const existing = await db
    .select({
      id: userSubscriptionTable.id,
      plan: userSubscriptionTable.plan,
      currentPeriodEnd: userSubscriptionTable.currentPeriodEnd,
    })
    .from(userSubscriptionTable)
    .where(
      and(
        eq(userSubscriptionTable.userId, userId),
        eq(userSubscriptionTable.status, SUBSCRIPTION_STATUS_ACTIVE)
      )
    )
    .limit(1);
  const current = existing[0];

  if (!active) {
    if (current !== undefined)
      await db
        .update(userSubscriptionTable)
        .set({ status: SUBSCRIPTION_STATUS_CANCELLED, updatedAt: new Date() })
        .where(eq(userSubscriptionTable.id, current.id));
    return undefined;
  }

  // Already live -- including a row whose period has elapsed but which
  // nothing has swept yet. Extending it would be a different operation
  // from "make sure this user has access", which is what this is.
  if (current !== undefined && current.currentPeriodEnd > new Date())
    return { plan: current.plan, currentPeriodEnd: current.currentPeriodEnd };

  // A lapsed-but-still-'active' row has to be closed first, or the new
  // period collides with it on unique_active_subscription.
  if (current !== undefined)
    await db
      .update(userSubscriptionTable)
      .set({ status: 'expired', updatedAt: new Date() })
      .where(eq(userSubscriptionTable.id, current.id));

  const now = new Date();
  const currentPeriodEnd = new Date(now.getTime() + days * 24 * 60 * 60 * 1000);
  await db.insert(userSubscriptionTable).values({
    userId,
    plan,
    status: SUBSCRIPTION_STATUS_ACTIVE,
    currentPeriodStart: now,
    currentPeriodEnd,
    createdAt: now,
  });

  return { plan, currentPeriodEnd };
};

/**
 * Records one paid period, as a payment provider's webhook sees it.
 *
 * Distinct from setSubscription, which answers "make sure this user has
 * access" and does nothing when they already do. This one always appends
 * a period, because it is called once per successful charge and the user
 * has paid for every one of them. Calling it twice for the same charge
 * would hand out two periods, so the *caller* owes idempotency -- the
 * webhook gets it from payment_charge's UNIQUE(gwsr), not from here.
 *
 * Three cases, and the awkward one is the middle:
 *
 * - nothing live: the period starts now.
 * - still entitled (an early renewal, or a cancelled period that has not
 *   run out): the new period queues behind the furthest-out entitlement
 *   rather than overwriting it, so renewing or switching plan mid-period
 *   never costs the user days they already paid for. This is also what
 *   makes a plan change work at all -- ECPay cannot amend an agreement,
 *   so changing plan means a new agreement charging immediately, and the
 *   fairness has to come from here.
 * - a row still marked 'active' whose period has elapsed: it has to be
 *   closed before the insert or it collides on unique_active_subscription.
 */
export const renewSubscriptionPeriod = async (
  db: Db,
  userId: number,
  plan: RecurringPlan,
  provider: string,
  providerRef: string
): Promise<{ currentPeriodStart: Date; currentPeriodEnd: Date }> => {
  const now = new Date();

  // At most one, enforced by the generated activeUserId column.
  const [live] = await db
    .select({ id: userSubscriptionTable.id })
    .from(userSubscriptionTable)
    .where(
      and(
        eq(userSubscriptionTable.userId, userId),
        eq(userSubscriptionTable.status, SUBSCRIPTION_STATUS_ACTIVE)
      )
    )
    .limit(1);

  // The furthest-out end, not the newest row: picking by recency could
  // shorten someone whose longer period was recorded first.
  const [entitled] = await db
    .select({
      plan: userSubscriptionTable.plan,
      currentPeriodEnd: userSubscriptionTable.currentPeriodEnd,
    })
    .from(userSubscriptionTable)
    .where(
      and(
        eq(userSubscriptionTable.userId, userId),
        inArray(userSubscriptionTable.status, [
          SUBSCRIPTION_STATUS_ACTIVE,
          SUBSCRIPTION_STATUS_CANCELLED,
        ]),
        gt(userSubscriptionTable.currentPeriodEnd, now)
      )
    )
    .orderBy(desc(userSubscriptionTable.currentPeriodEnd))
    .limit(1);

  // Subtracting the grace recovers the moment the previous period was
  // actually paid up to. Chaining onto the stored end instead would add
  // the grace again every cycle until it was worth more than a month.
  //
  // Only for a period that has grace in it. A day-pass period does not
  // -- dayPassEnd adds exactly the days sold -- so subtracting here
  // would start the agreement three days before the pass runs out and
  // quietly eat three days somebody paid for.
  const currentPeriodStart =
    entitled === undefined
      ? now
      : new Date(
          Math.max(
            now.getTime(),
            entitled.currentPeriodEnd.getTime() -
              (storedEndIncludesGrace(entitled.plan) ? RENEWAL_GRACE_MS : 0)
          )
        );

  if (live !== undefined)
    await db
      .update(userSubscriptionTable)
      .set({ status: 'expired', updatedAt: now })
      .where(eq(userSubscriptionTable.id, live.id));

  const currentPeriodEnd = new Date(
    nominalPeriodEnd(plan, currentPeriodStart).getTime() + RENEWAL_GRACE_MS
  );

  await db.insert(userSubscriptionTable).values({
    userId,
    plan: plan.code,
    status: SUBSCRIPTION_STATUS_ACTIVE,
    currentPeriodStart,
    currentPeriodEnd,
    provider,
    providerRef,
    createdAt: now,
    updatedAt: now,
  });

  return { currentPeriodStart, currentPeriodEnd };
};

/**
 * Whether a stored period's `current_period_end` has the renewal grace
 * baked into it.
 *
 * Recurring periods do; day passes do not. The distinction matters only
 * when chaining a new period onto an existing one: subtract the grace
 * from a recurring end to recover the moment it was really paid up to,
 * but subtracting it from a day pass would take back three days the user
 * bought.
 *
 * A plan code the catalog does not have is treated as ungraced, which is
 * the answer `grant` needs and the reason it is not in `PLANS`: a granted
 * end is exact. For a retired code it errs towards three extra days
 * rather than silently shortening access somebody paid for, which is the
 * direction to be wrong in.
 */
const storedEndIncludesGrace = (planCode: string): boolean => {
  const plan = findPlan(planCode);
  return plan !== undefined && plan.kind === 'recurring';
};

/**
 * When the provider is expected to charge again, or null when nothing is.
 *
 * `current_period_end` is not that date and must not be shown as one:
 * it has RENEWAL_GRACE_DAYS added, so printing it as the next charge
 * date overstated it by three days on every screen that did. On the
 * monthly plan "about a month" hid that; on the one-day test plan it
 * read as four days, which is how it was noticed.
 *
 * Subtracting the grace is exact rather than approximate -- it is the
 * same arithmetic renewSubscriptionPeriod did to get here, run
 * backwards, so this returns nominalPeriodEnd to the millisecond.
 *
 * Null for a period with no grace in it, which is a period nothing is
 * scheduled to renew: a day pass, or a plan code the catalog no longer
 * has. Null is the honest answer there, not a date three days early.
 *
 * It does not promise ECPay will actually charge. An agreement whose
 * `execTimes` are exhausted is `terminated` at their end and still
 * `active` at ours -- we only learn by notifications stopping -- so a
 * caller displaying this says "about", as the UI does.
 */
export const nextChargeAt = (planCode: string, currentPeriodEnd: Date): Date | null =>
  storedEndIncludesGrace(planCode)
    ? new Date(currentPeriodEnd.getTime() - RENEWAL_GRACE_MS)
    : null;

/**
 * Adds a day pass's days to a user's entitlement.
 *
 * Stacks rather than replaces: the days go onto whichever is later, now
 * or the furthest-out period the user is still entitled to. Buying a pass
 * while subscribed, or buying a second pass, therefore never discards
 * time already paid for -- which is the whole reason the day-based plans
 * exist alongside the recurring one.
 *
 * Mirrors renewSubscriptionPeriod's shape (close the live row, insert the
 * next) rather than updating the existing row in place, because
 * user_subscription is one row per period by design and the history is
 * the point. The difference is only in where the end comes from.
 */
export const extendSubscriptionByDays = async (
  db: Db,
  userId: number,
  plan: DayPassPlan,
  provider: string,
  providerRef: string
): Promise<{ currentPeriodStart: Date; currentPeriodEnd: Date }> => {
  const now = new Date();

  // At most one, enforced by the generated activeUserId column.
  const [live] = await db
    .select({ id: userSubscriptionTable.id })
    .from(userSubscriptionTable)
    .where(
      and(
        eq(userSubscriptionTable.userId, userId),
        eq(userSubscriptionTable.status, SUBSCRIPTION_STATUS_ACTIVE)
      )
    )
    .limit(1);

  // The furthest-out end, not the newest row -- picking by recency could
  // shorten someone whose longer period was recorded first. A cancelled
  // period counts: it still grants access until it runs out.
  const [entitled] = await db
    .select({
      plan: userSubscriptionTable.plan,
      currentPeriodEnd: userSubscriptionTable.currentPeriodEnd,
    })
    .from(userSubscriptionTable)
    .where(
      and(
        eq(userSubscriptionTable.userId, userId),
        inArray(userSubscriptionTable.status, [
          SUBSCRIPTION_STATUS_ACTIVE,
          SUBSCRIPTION_STATUS_CANCELLED,
        ]),
        gt(userSubscriptionTable.currentPeriodEnd, now)
      )
    )
    .orderBy(desc(userSubscriptionTable.currentPeriodEnd))
    .limit(1);

  const currentPeriodStart =
    entitled === undefined
      ? now
      : new Date(
          Math.max(
            now.getTime(),
            entitled.currentPeriodEnd.getTime() -
              (storedEndIncludesGrace(entitled.plan) ? RENEWAL_GRACE_MS : 0)
          )
        );

  if (live !== undefined)
    await db
      .update(userSubscriptionTable)
      .set({ status: 'expired', updatedAt: now })
      .where(eq(userSubscriptionTable.id, live.id));

  // No grace added. A day pass is paid up front for an exact number of
  // days with nothing scheduled to follow it, so there is no provider
  // clock to be out of step with -- grace here would simply be three free
  // days on every purchase, 10% of the 30-day plan.
  const currentPeriodEnd = dayPassEnd(plan, currentPeriodStart);

  await db.insert(userSubscriptionTable).values({
    userId,
    plan: plan.code,
    status: SUBSCRIPTION_STATUS_ACTIVE,
    currentPeriodStart,
    currentPeriodEnd,
    provider,
    providerRef,
    createdAt: now,
    updatedAt: now,
  });

  return { currentPeriodStart, currentPeriodEnd };
};
