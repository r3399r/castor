import { and, eq, gt } from 'drizzle-orm';
import { MySql2Database } from 'drizzle-orm/mysql2';
import { paymentOrderTable, paymentPurchaseTable } from 'src/db/schema';
import { cancelPeriodOrder } from 'src/lib/ecpay';
import { ORDER_STATUS_ACTIVE, ORDER_STATUS_CANCELLED } from 'src/lib/paymentOrder';
import {
  PURCHASE_STATUS_EXPIRED,
  PURCHASE_STATUS_PAID,
  purchaseTimedOut,
} from 'src/lib/paymentPurchase';

type Db = MySql2Database;

/**
 * Closes day-pass purchases that can no longer be paid.
 *
 * Cosmetic rather than load-bearing: an unpaid purchase grants nothing
 * whatever its status says, so nothing depends on this running. It exists
 * so the user's own screen can say "過期" instead of leaving a virtual
 * account on display that no longer works, and so the sweep below has a
 * smaller set to scan.
 *
 * That first sentence was false for four days, and why is worth keeping.
 * The checkout guard asked for `status IN ('created','awaiting')` with no
 * deadline attached, which quietly made it depend on this job: until a
 * row was swept, it refused that user a recurring agreement. A `created`
 * row has no code and so no expiry to pass, this swept none of them, and
 * an abandoned card checkout therefore locked its user out of subscribing
 * permanently -- behind "請稍後再試", with no screen showing the row that
 * did it. The guard now asks `purchaseStillOpen`, which carries its own
 * deadline, and this is cosmetic again.
 *
 * Both kinds are closed here, by the exact complement of the guard's
 * question, so the two cannot drift apart again.
 */
export const expireUnpaidPurchases = async (db: Db): Promise<number> => {
  const now = new Date();
  const [{ affectedRows }] = await db
    .update(paymentPurchaseTable)
    .set({ status: PURCHASE_STATUS_EXPIRED, updatedAt: now })
    .where(purchaseTimedOut(now));

  if (affectedRows > 0) console.log(`expired ${affectedRows} unpaid day-pass purchases`);
  return affectedRows;
};

/**
 * Stops a recurring agreement once the same user has paid for a day pass.
 *
 * Why here and not in the webhook that recorded the payment: cancelling
 * is an outbound call to ECPay, and that webhook is a callback ECPay
 * allows ten seconds and rate-limits -- their notes say too-frequent
 * calls answer HTTP 403 and need a 30-minute wait. Inside the callback a
 * failure has only bad options: throw, and a payment that really happened
 * rolls back; swallow, and the user keeps being charged monthly with
 * nothing recording that they should not be. Out here it can simply be
 * retried tomorrow.
 *
 * Why there is no "cancel requested" column: the work is derivable from
 * state the payment already wrote -- a pass paid after the agreement
 * began, next to an active order. That also makes it self-clearing,
 * because cancelling the order is what stops it matching.
 *
 * `paid_at > created_at` is the whole of "superseded", and leaving it
 * out was a bug: matching on "this user has ever paid for a pass" meant
 * a pass bought and used up months ago cancelled the agreement the user
 * signed today, the night they signed it -- every time they tried, with
 * nothing on screen explaining it. Since 2026-11-24 the checkout refuses
 * a pass while an agreement is live, so the one path that still reaches
 * here is the slow one it was written for: a code or ATM slip issued
 * before the agreement existed and paid days afterwards.
 *
 * The delay costs at most one extra charge, and only if a monthly
 * authorisation happens to fall inside the same day. That charge is not
 * lost either -- it extends the subscription further.
 */
export const cancelOrdersSupersededByDayPass = async (db: Db): Promise<number> => {
  // One row per order however many passes match it, hence distinct: the
  // join is only here to ask "is there such a pass".
  const orders = await db
    .selectDistinct({
      id: paymentOrderTable.id,
      userId: paymentOrderTable.userId,
      merchantTradeNo: paymentOrderTable.merchantTradeNo,
    })
    .from(paymentOrderTable)
    .innerJoin(
      paymentPurchaseTable,
      and(
        eq(paymentPurchaseTable.userId, paymentOrderTable.userId),
        eq(paymentPurchaseTable.status, PURCHASE_STATUS_PAID),
        // NULL on either side drops the row, which is the answer we
        // want: a purchase with no paid_at was never paid.
        gt(paymentPurchaseTable.paidAt, paymentOrderTable.createdAt)
      )
    )
    .where(eq(paymentOrderTable.status, ORDER_STATUS_ACTIVE));

  let cancelled = 0;
  for (const order of orders) {
    try {
      // 'alreadyStopped' is success here too, and it matters more than
      // anywhere else: this runs nightly, so an agreement ECPay had
      // finished with would otherwise be retried and logged as a failure
      // every night for as long as the row existed.
      if ((await cancelPeriodOrder(order.merchantTradeNo)) === 'alreadyStopped')
        console.log(
          `ECPay had already stopped superseded order ${order.id} ` +
            `(${order.merchantTradeNo}), cancelling it locally`
        );
    } catch (error) {
      // Left active on purpose, so tomorrow's run tries again. Marking it
      // cancelled locally after a failed cancel would be the worst
      // outcome available: ECPay would keep charging and nothing here
      // would ever look at it again.
      console.error(
        `failed to cancel superseded order ${order.id} (${order.merchantTradeNo})`,
        error
      );
      continue;
    }

    await db
      .update(paymentOrderTable)
      .set({ status: ORDER_STATUS_CANCELLED, cancelledAt: new Date(), updatedAt: new Date() })
      .where(eq(paymentOrderTable.id, order.id));
    cancelled += 1;
    console.log(
      `cancelled recurring order ${order.id} for userId=${order.userId}: superseded by a day pass`
    );
  }

  // Entitlement is deliberately untouched. The user keeps every day they
  // paid for -- the agreement stopping is not the period ending.
  return cancelled;
};
