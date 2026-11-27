import { desc, eq } from 'drizzle-orm';
import { afterAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { app } from 'src/app';
import { closeDb, getDb } from 'src/db/client';
import {
  paymentChargeTable,
  paymentOrderTable,
  paymentPurchaseTable,
  userSubscriptionTable,
  userTable,
} from 'src/db/schema';

vi.mock('src/lib/firebaseAdmin', () => ({ verifyIdToken: vi.fn(), verifyIdTokenUid: vi.fn() }));
import { verifyIdTokenUid } from 'src/lib/firebaseAdmin';

// Only the one function that would reach ECPay over the network is
// replaced. The signing stays real, so what the webhook tests feed in is
// signed exactly the way ECPay signs it.
vi.mock('src/lib/ecpay', async (importOriginal) => ({
  ...(await importOriginal<typeof import('src/lib/ecpay')>()),
  cancelPeriodOrder: vi.fn(),
}));
import { cancelPeriodOrder, genCheckMacValue } from 'src/lib/ecpay';
import { getInfoPlansResponseSchema } from 'src/routes/info';
import { subscriptionStatusSchema } from 'src/routes/subscription';

const FIXTURE_UID = 'payment-fixture-uid';
const DAY_MS = 24 * 60 * 60 * 1000;
const MINUTE_MS = 60 * 1000;

const clearTables = async () => {
  const db = getDb();
  // Charges reference orders; orders, purchases and subscriptions all
  // reference user. payment_purchase is cleared here even though this file
  // never writes it: `delete from user` below fails on its foreign key if
  // any row survives, which is what happens when a file that does write it
  // has run first.
  await db.delete(paymentChargeTable);
  await db.delete(paymentOrderTable);
  await db.delete(paymentPurchaseTable);
  await db.delete(userSubscriptionTable);
  await db.delete(userTable);
};

const seedUser = async () => {
  const [{ insertId }] = await getDb()
    .insert(userTable)
    .values({ firebaseUid: FIXTURE_UID, email: `${FIXTURE_UID}@example.com`, createdAt: new Date() });
  return insertId;
};

const seedOrder = async (
  userId: number,
  { merchantTradeNo = 'CSTEST1', status = 'created', plan = 'monthly' } = {}
) => {
  const [{ insertId }] = await getDb().insert(paymentOrderTable).values({
    userId,
    plan,
    provider: 'ecpay',
    merchantTradeNo,
    status,
    periodType: plan === 'annual' ? 'Y' : 'M',
    frequency: 1,
    execTimes: 99,
    periodAmount: plan === 'annual' ? 1990 : 199,
    createdAt: new Date(),
    updatedAt: new Date(),
  });
  return insertId;
};

/** A notification body, signed the way ECPay signs one. */
const notification = (fields: Record<string, string>): string => {
  const signed = { ...fields, CheckMacValue: genCheckMacValue(fields) };
  return new URLSearchParams(signed).toString();
};

const postWebhook = (path: string, body: string) =>
  app.request(path, {
    method: 'POST',
    // Deliberately no Content-Type: CloudFront does not forward it, so
    // the handler must not need it. A test that sent one would pass
    // while production failed.
    body,
  });

const subscriptionsOf = async (userId: number) =>
  getDb()
    .select()
    .from(userSubscriptionTable)
    .where(eq(userSubscriptionTable.userId, userId))
    .orderBy(desc(userSubscriptionTable.id));

describe('payment', () => {
  beforeEach(async () => {
    vi.resetAllMocks();
    process.env.ECPAY_MERCHANT_ID = '3002607';
    process.env.ECPAY_HASH_KEY = 'pwFHCqoQZGmho4w6';
    process.env.ECPAY_HASH_IV = 'EkRm7iFT261dpevs';
    process.env.PUBLIC_BASE_URL = 'https://example.test';
    delete process.env.ECPAY_MODE;
    await clearTables();
  });

  afterAll(async () => {
    await clearTables();
    await closeDb();
  });

  describe('POST /api/payment/checkout', () => {
    it('rejects with 401 when there is no valid identity', async () => {
      const res = await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: 'monthly' }),
      });
      expect(res.status).toBe(401);
    });

    it('records a created order and returns a form that verifies', async () => {
      const userId = await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      const res = await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: 'monthly' }),
      });
      expect(res.status).toBe(200);
      const body = (await res.json()) as { action: string; params: Record<string, string> };

      expect(body.action).toContain('payment-stage.ecpay.com.tw');
      expect(body.params.TotalAmount).toBe('179');
      expect(body.params.ChoosePayment).toBe('Credit');

      const [order] = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.userId, userId));
      expect(order.status).toBe('created');
      expect(order.merchantTradeNo).toBe(body.params.MerchantTradeNo);
    });

    it('checks out the test-only daily plan while ECPay is not in production', async () => {
      // Its whole purpose: a one-day period, so ECPay's scheduler fires
      // PeriodReturnURL tomorrow rather than next month.
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      const res = await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: 'testDaily' }),
      });
      expect(res.status).toBe(200);
      const body = (await res.json()) as { params: Record<string, string> };
      expect(body.params.PeriodType).toBe('D');
      expect(body.params.Frequency).toBe('1');
      expect(body.params.ExecTimes).toBe('2');
      expect(body.params.TotalAmount).toBe('10');
      expect(body.params.PeriodAmount).toBe('10');
      expect(body.params.PeriodReturnURL).toContain('/api/webhook/ecpay/period');
    });

    it('refuses the test-only plan as an unknown code in production', async () => {
      // A NT$10 daily agreement against a real card is the failure this
      // gate exists for. 404 rather than 403 on purpose: in production
      // the code simply does not exist.
      process.env.ECPAY_MODE = 'production';
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      const res = await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: 'testDaily' }),
      });
      expect(res.status).toBe(404);
      expect(((await res.json()) as { code?: string }).code).toBe('UNKNOWN_PLAN');
    });

    // Nothing is charged until the webhook says so, so a checkout alone
    // must not hand out access.
    it('grants no entitlement by itself', async () => {
      const userId = await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: 'monthly' }),
      });

      expect(await subscriptionsOf(userId)).toEqual([]);
    });


    describe('one kind of paid access at a time', () => {
      const checkoutMonthly = async () => {
        vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);
        return app.request('/api/payment/checkout', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ plan: 'monthly' }),
        });
      };

      const seedPeriod = async (
        userId: number,
        { plan = 'monthly', status = 'active', endsInDays = 10 } = {}
      ) =>
        getDb().insert(userSubscriptionTable).values({
          userId,
          plan,
          status,
          currentPeriodStart: new Date(Date.now() - DAY_MS),
          currentPeriodEnd: new Date(Date.now() + endsInDays * DAY_MS),
          createdAt: new Date(),
        });

      it('refuses a recurring agreement while a day pass is still running', async () => {
        const userId = await seedUser();
        await seedPeriod(userId, { plan: 'days90' });

        const res = await checkoutMonthly();

        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({ code: 'ALREADY_ENTITLED' });
        // Nothing was written: an order created here would be charged
        // the moment the user reached ECPay's page.
        expect(await getDb().select().from(paymentOrderTable)).toEqual([]);
      });

      /**
       * A day-pass purchase in whatever state it has to be found in.
       *
       * Only `status`, `expireAt` and `createdAt` matter to the guard --
       * between them they say whether money could still arrive -- and
       * the rest is what checkout would have written. Spelt out per
       * case, because every case below is one of those three differing.
       */
      let slips = 0;
      const seedSlip = async (
        userId: number,
        row: {
          status: string;
          choosePayment?: string;
          expireAt?: Date | null;
          createdAt?: Date;
        }
      ) => {
        slips += 1;
        await getDb()
          .insert(paymentPurchaseTable)
          .values({
            userId,
            plan: 'days90',
            provider: 'ecpay',
            merchantTradeNo: `CSDP${String(slips).padStart(4, '0')}`,
            amount: 549,
            days: 90,
            choosePayment: 'ATM',
            expireAt: null,
            createdAt: new Date(),
            updatedAt: new Date(),
            ...row,
          });
      };

      it('refuses while an unpaid day-pass slip is still open', async () => {
        // The one path that would otherwise reach the housekeep sweep:
        // the slip is paid days later, supersedes the agreement, and the
        // user's auto-renew disappears overnight with nothing having
        // warned them.
        const userId = await seedUser();
        await seedSlip(userId, {
          status: 'awaiting',
          expireAt: new Date(Date.now() + 6 * DAY_MS),
        });

        const res = await checkoutMonthly();

        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({ code: 'PENDING_DAY_PASS' });
      });

      it('lets the user subscribe the moment the slip stops being payable', async () => {
        // Not "once the housekeep sweep has relabelled it". The guard
        // asking for `status IN (...)` is what made the two indis-
        // tinguishable, and it cost the user up to a day of being
        // refused by a slip no ATM would have taken either.
        const userId = await seedUser();
        await seedSlip(userId, {
          status: 'awaiting',
          expireAt: new Date(Date.now() - 60 * MINUTE_MS),
          createdAt: new Date(Date.now() - 8 * DAY_MS),
        });

        expect((await checkoutMonthly()).status).toBe(200);
      });

      it('refuses while ECPay\u2019s own page could still be open', async () => {
        // A card checkout from a minute ago. There is no code and so no
        // deadline to read: `created` plus the checkout window is the
        // whole of what is known about it.
        const userId = await seedUser();
        await seedSlip(userId, {
          status: 'created',
          choosePayment: 'Credit',
          createdAt: new Date(Date.now() - MINUTE_MS),
        });

        const res = await checkoutMonthly();

        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({ code: 'PENDING_DAY_PASS' });
      });

      it('releases a card payer who closed the tab', async () => {
        // The lockout this window exists for. A card payment never
        // reaches `awaiting`, so it never gets an expire_at, so the
        // sweep had nothing to expire and the row stayed open for good:
        // that user could never take out an agreement again, and all the
        // page would say was "請稍後再試".
        const userId = await seedUser();
        await seedSlip(userId, {
          status: 'created',
          choosePayment: 'Credit',
          createdAt: new Date(Date.now() - 31 * MINUTE_MS),
        });

        expect((await checkoutMonthly()).status).toBe(200);
      });

      it('falls back to the checkout window for a slip with no deadline stored', async () => {
        // Defensive: `awaiting` is written together with the expire_at
        // ECPay sent, so a NULL means their ExpireDate did not parse.
        // Unparsed must not mean unending -- that is the shape of the
        // bug -- and a code that really was issued is still protected
        // for as long as the checkout could plausibly be live.
        const userId = await seedUser();
        await seedSlip(userId, { status: 'awaiting', createdAt: new Date() });

        expect((await checkoutMonthly()).status).toBe(400);

        await getDb()
          .update(paymentPurchaseTable)
          .set({ createdAt: new Date(Date.now() - 31 * MINUTE_MS) })
          .where(eq(paymentPurchaseTable.userId, userId));

        expect((await checkoutMonthly()).status).toBe(200);
      });

      it('ignores a day-pass slip that has already lapsed', async () => {
        // `expired` cannot become `paid` under normal operation, so it
        // must not lock the user out of subscribing for good.
        const userId = await seedUser();
        await seedSlip(userId, { status: 'expired' });

        expect((await checkoutMonthly()).status).toBe(200);
      });

      it('lets a cancelled subscriber resume the same plan before it runs out', async () => {
        // The exception to the rule above: this adds no second kind of
        // access, it restores the one already there. Without it,
        // changing your mind an hour after cancelling would mean waiting
        // out the month first.
        const userId = await seedUser();
        await seedPeriod(userId, { plan: 'monthly', status: 'cancelled' });

        expect((await checkoutMonthly()).status).toBe(200);

        // A fresh agreement, because ECPay cannot restart a cancelled
        // one. The period it eventually pays for queues behind the one
        // already paid -- see the renewal tests above.
        const [order] = await getDb().select().from(paymentOrderTable);
        expect(order).toMatchObject({ plan: 'monthly', status: 'created' });
      });

      it('still refuses when the cancelled period is a day pass', async () => {
        // A pass row can read `cancelled` too -- that is what pressing
        // the old cancel button did to one. Resuming is only for the
        // plan being bought, so this is not it.
        const userId = await seedUser();
        await seedPeriod(userId, { plan: 'days30', status: 'cancelled' });

        const res = await checkoutMonthly();

        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({ code: 'ALREADY_ENTITLED' });
      });

      it('lets a lapsed subscriber start again', async () => {
        // Entitlement ended, so there is nothing to be confused with.
        const userId = await seedUser();
        await seedPeriod(userId, { plan: 'days30', status: 'expired', endsInDays: -1 });

        expect((await checkoutMonthly()).status).toBe(200);
      });
    });

    it('refuses to re-buy the plan the user is already paying for', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      const res = await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: 'monthly' }),
      });
      expect(res.status).toBe(400);
      expect(await res.json()).toMatchObject({ code: 'ALREADY_SUBSCRIBED' });
    });

    // ECPay cannot amend an agreement, so switching plan has to stop the
    // old one. If that call fails the whole request must roll back,
    // rather than leaving a user paying for two plans.
    //
    // The live order names `annual`, which the catalog no longer offers.
    // That is not a contrivance to keep this test alive: it is the only
    // shape this branch can still take now that there is one recurring
    // plan, and it is what a subscriber on the retired yearly plan
    // actually hits when they buy the current one.
    it('stops the previous agreement when switching plan', async () => {
      const userId = await seedUser();
      await seedOrder(userId, {
        status: 'active',
        merchantTradeNo: 'CSOLD1',
        plan: 'annual',
      });
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      const res = await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: 'monthly' }),
      });
      expect(res.status).toBe(200);
      expect(vi.mocked(cancelPeriodOrder)).toHaveBeenCalledWith('CSOLD1');

      const [old] = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.merchantTradeNo, 'CSOLD1'));
      expect(old.status).toBe('cancelled');
    });

    it('rolls everything back when ECPay refuses the cancellation', async () => {
      const userId = await seedUser();
      await seedOrder(userId, {
        status: 'active',
        merchantTradeNo: 'CSOLD1',
        plan: 'annual',
      });
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);
      vi.mocked(cancelPeriodOrder).mockRejectedValue(new Error('ECPay said no'));

      const res = await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: 'monthly' }),
      });
      expect(res.status).toBe(500);

      const orders = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.userId, userId));
      expect(orders).toHaveLength(1);
      expect(orders[0].status).toBe('active');
    });
  });

  describe('POST /api/webhook/ecpay/notify', () => {
    const paidBody = (merchantTradeNo = 'CSTEST1', tradeNo = 'EC0001') =>
      notification({
        MerchantID: '3002607',
        MerchantTradeNo: merchantTradeNo,
        RtnCode: '1',
        RtnMsg: '交易成功',
        TradeAmt: '199',
        TradeNo: tradeNo,
        PaymentDate: '2024/03/12 15:30:23',
        PaymentType: 'Credit_CreditCard',
        SimulatePaid: '0',
      });

    it('grants a period and activates the order', async () => {
      const userId = await seedUser();
      await seedOrder(userId);

      const res = await postWebhook('/api/webhook/ecpay/notify', paidBody());
      expect(res.status).toBe(200);
      // The exact string ECPay needs; anything else and it retries.
      expect(await res.text()).toBe('1|OK');

      const subs = await subscriptionsOf(userId);
      expect(subs).toHaveLength(1);
      expect(subs[0].status).toBe('active');
      expect(subs[0].plan).toBe('monthly');
      expect(subs[0].provider).toBe('ecpay');
      expect(subs[0].providerRef).toBe('CSTEST1');
      expect(subs[0].currentPeriodEnd.getTime()).toBeGreaterThan(Date.now());

      const [order] = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.userId, userId));
      expect(order.status).toBe('active');
      expect(order.ecpayTradeNo).toBe('EC0001');
    });

    // The failure this whole design is built around: ECPay retries any
    // notification it did not get 1|OK for, and a second period is both
    // free money for the user and invisible to us.
    it('does not grant twice when ECPay retries the same notification', async () => {
      const userId = await seedUser();
      await seedOrder(userId);

      const first = await postWebhook('/api/webhook/ecpay/notify', paidBody());
      const second = await postWebhook('/api/webhook/ecpay/notify', paidBody());
      expect(first.status).toBe(200);
      expect(second.status).toBe(200);
      expect(await second.text()).toBe('1|OK');

      expect(await subscriptionsOf(userId)).toHaveLength(1);
      const charges = await getDb().select().from(paymentChargeTable);
      expect(charges).toHaveLength(1);
    });

    it('rejects a payload whose signature does not check out', async () => {
      const userId = await seedUser();
      await seedOrder(userId);

      const tampered = new URLSearchParams({
        MerchantID: '3002607',
        MerchantTradeNo: 'CSTEST1',
        RtnCode: '1',
        TradeAmt: '199',
        TradeNo: 'EC0001',
        CheckMacValue: 'F'.repeat(64),
      }).toString();

      const res = await postWebhook('/api/webhook/ecpay/notify', tampered);
      expect(res.status).toBe(400);
      expect(await subscriptionsOf(userId)).toEqual([]);
      expect(await getDb().select().from(paymentChargeTable)).toEqual([]);
    });

    // The signature check is constant-time, and the primitive behind it
    // throws when the two values differ in length. The case above cannot
    // catch that, because a 64-character forgery is the same length as a
    // real digest. A throw would surface as a 500, and ECPay answers a
    // 500 by re-sending the notification up to four times.
    it('rejects a truncated signature with 400 rather than failing', async () => {
      const userId = await seedUser();
      await seedOrder(userId);

      const truncated = new URLSearchParams({
        MerchantID: '3002607',
        MerchantTradeNo: 'CSTEST1',
        RtnCode: '1',
        TradeAmt: '199',
        TradeNo: 'EC0001',
        CheckMacValue: 'F',
      }).toString();

      const res = await postWebhook('/api/webhook/ecpay/notify', truncated);
      expect(res.status).toBe(400);
      expect(await subscriptionsOf(userId)).toEqual([]);
      expect(await getDb().select().from(paymentChargeTable)).toEqual([]);
    });

    it('marks a declined first authorisation failed and grants nothing', async () => {
      const userId = await seedUser();
      await seedOrder(userId);

      const res = await postWebhook(
        '/api/webhook/ecpay/notify',
        notification({
          MerchantID: '3002607',
          MerchantTradeNo: 'CSTEST1',
          RtnCode: '10100058',
          RtnMsg: '請確認卡片資訊',
          TradeAmt: '199',
          TradeNo: 'EC0001',
        })
      );
      expect(res.status).toBe(200);

      expect(await subscriptionsOf(userId)).toEqual([]);
      const [order] = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.userId, userId));
      expect(order.status).toBe('failed');
    });

    // A back-office test replay looks exactly like a real payment.
    it('grants nothing for a simulated payment', async () => {
      const userId = await seedUser();
      await seedOrder(userId);

      const res = await postWebhook(
        '/api/webhook/ecpay/notify',
        notification({
          MerchantID: '3002607',
          MerchantTradeNo: 'CSTEST1',
          RtnCode: '1',
          TradeAmt: '199',
          TradeNo: 'EC0001',
          SimulatePaid: '1',
        })
      );
      expect(res.status).toBe(200);
      expect(await subscriptionsOf(userId)).toEqual([]);
    });

    it('acknowledges a notification for an order it has never seen', async () => {
      const res = await postWebhook('/api/webhook/ecpay/notify', paidBody('CSUNKNOWN'));
      // Retrying would not help, so it is acknowledged rather than left
      // to bounce until ECPay gives up.
      expect(res.status).toBe(200);
      expect(await res.text()).toBe('1|OK');
    });
  });

  describe('POST /api/webhook/ecpay/period', () => {
    const renewalBody = (gwsr: string) =>
      notification({
        MerchantID: '3002607',
        MerchantTradeNo: 'CSTEST1',
        RtnCode: '1',
        RtnMsg: '成功',
        Amount: '199',
        gwsr,
        process_date: '2024/04/12 15:30:23',
        auth_code: '777777',
        TotalSuccessTimes: '2',
      });

    // ECPay's own page for this notification contradicts itself: the
    // field list names ProcessDate and AuthCode, the schema beside it
    // names process_date and auth_code. Reading only one spelling loses
    // the authorisation date and code on every renewal, and loses them
    // quietly -- both columns are nullable and nothing branches on them,
    // so the first sign of it would be a reconciliation that cannot be
    // done.
    it('records the authorisation details under either spelling', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });

      const pascalCase = notification({
        MerchantID: '3002607',
        MerchantTradeNo: 'CSTEST1',
        RtnCode: '1',
        RtnMsg: '成功',
        Amount: '199',
        gwsr: '77777777',
        ProcessDate: '2024/04/12 15:30:23',
        AuthCode: '654321',
        TotalSuccessTimes: '2',
      });

      const res = await postWebhook('/api/webhook/ecpay/period', pascalCase);
      expect(res.status).toBe(200);

      const [charge] = await getDb().select().from(paymentChargeTable);
      expect(charge.authCode).toBe('654321');
      expect(charge.processDate).not.toBeNull();
    });

    it('queues the renewed period behind the one already paid for', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });
      const existingEnd = new Date(Date.now() + 5 * DAY_MS);
      await getDb().insert(userSubscriptionTable).values({
        userId,
        plan: 'monthly',
        status: 'active',
        currentPeriodStart: new Date(Date.now() - 25 * DAY_MS),
        currentPeriodEnd: existingEnd,
        provider: 'ecpay',
        providerRef: 'CSTEST1',
        createdAt: new Date(),
      });

      const res = await postWebhook('/api/webhook/ecpay/period', renewalBody('88888888'));
      expect(res.status).toBe(200);

      const subs = await subscriptionsOf(userId);
      expect(subs).toHaveLength(2);
      const [latest, previous] = subs;
      // The superseded period is closed so the new one can be the single
      // active row the unique index allows.
      expect(previous.status).toBe('expired');
      expect(latest.status).toBe('active');
      // The new period starts where the old one was actually paid up to,
      // not at "now" -- renewing early must not cost the user days.
      expect(latest.currentPeriodStart.getTime()).toBeGreaterThan(Date.now() + DAY_MS);
      expect(latest.currentPeriodEnd.getTime()).toBeGreaterThan(existingEnd.getTime());
    });

    // The grace is added to every stored period end; chaining onto it
    // instead of onto the nominal end would compound it into more than a
    // free month a year.
    it('does not compound the renewal grace across periods', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });

      await postWebhook('/api/webhook/ecpay/period', renewalBody('1001'));
      await postWebhook('/api/webhook/ecpay/period', renewalBody('1002'));
      await postWebhook('/api/webhook/ecpay/period', renewalBody('1003'));

      const subs = await subscriptionsOf(userId);
      expect(subs).toHaveLength(3);
      const first = subs[2];
      const last = subs[0];
      // Three monthly periods from the same start: about 92 days, plus
      // one grace. Compounding would add three.
      const spanDays =
        (last.currentPeriodEnd.getTime() - first.currentPeriodStart.getTime()) / DAY_MS;
      expect(spanDays).toBeGreaterThan(89 + 3);
      expect(spanDays).toBeLessThan(93 + 3.5);
    });

    /**
     * What a client may print as the next charge date.
     *
     * Every stored period end has RENEWAL_GRACE_DAYS added to it, so a
     * screen reading `expiresAt` as a billing date is three days late.
     * That was invisible on the monthly plan and glaring on the one-day
     * test plan, where it rendered as a charge four days out.
     */
    it('reports a charge date a month out, not the graced period end', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });

      await postWebhook('/api/webhook/ecpay/period', renewalBody('3001'));

      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);
      const body = (await (await app.request('/api/subscription/me')).json()) as {
        autoRenew: boolean;
        expiresAt: string;
        nextChargeAt: string;
      };

      const [period] = await subscriptionsOf(userId);
      expect(body.autoRenew).toBe(true);
      // Exactly the grace, recovered: this is the stored end's own
      // arithmetic run backwards, not an estimate.
      expect(new Date(body.expiresAt).getTime() - new Date(body.nextChargeAt).getTime()).toBe(
        3 * DAY_MS
      );
      expect(new Date(body.nextChargeAt).getTime()).toBe(
        period.currentPeriodEnd.getTime() - 3 * DAY_MS
      );
      // And a month from the period's start rather than a month and
      // three days, which is what the old screens said.
      const daysOut =
        (new Date(body.nextChargeAt).getTime() - period.currentPeriodStart.getTime()) / DAY_MS;
      expect(daysOut).toBeGreaterThan(27);
      expect(daysOut).toBeLessThan(32);
    });

    it('treats each authorisation as distinct even on the same order', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });

      await postWebhook('/api/webhook/ecpay/period', renewalBody('2001'));
      await postWebhook('/api/webhook/ecpay/period', renewalBody('2001'));
      await postWebhook('/api/webhook/ecpay/period', renewalBody('2002'));

      expect(await subscriptionsOf(userId)).toHaveLength(2);
    });

    /**
     * The shape ECPay's scheduler really sends, which is not the shape
     * their field table promises.
     *
     * The first real renewal this codebase ever received (testDaily,
     * 2026-11-29) had RtnCode=1, an auth_code and a process_date, and no
     * usable gwsr or TradeNo at all. Every test above hands the handler a
     * gwsr, so the one case production hits was the one case uncovered:
     * the charge was recorded, the grant refused, and `1|OK` returned --
     * which tells ECPay never to resend it. Money taken, period lost.
     */
    const gwsrlessRenewal = (totalSuccessTimes: string) =>
      notification({
        MerchantID: '3002607',
        MerchantTradeNo: 'CSTEST1',
        RtnCode: '1',
        RtnMsg: 'success',
        Amount: '199',
        // As an unusable Int arrives, and with no TradeNo beside it.
        gwsr: '0',
        process_date: '2024/04/12 15:30:23',
        auth_code: '777777',
        TotalSuccessTimes: totalSuccessTimes,
      });

    it('grants a renewal that arrives without a gwsr or a TradeNo', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });

      const res = await postWebhook('/api/webhook/ecpay/period', gwsrlessRenewal('2'));
      expect(res.status).toBe(200);
      expect(await res.text()).toBe('1|OK');

      const [period] = await subscriptionsOf(userId);
      expect(period.status).toBe('active');
      expect(period.currentPeriodEnd.getTime()).toBeGreaterThan(Date.now());
    });

    // The reason `0` cannot simply be accepted as the key: it is the same
    // on every charge of every agreement, so the second period would be
    // filed as a duplicate of the first. The agreement and the charge
    // count identify it instead.
    it('deduplicates a gwsr-less renewal without merging distinct periods', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });

      await postWebhook('/api/webhook/ecpay/period', gwsrlessRenewal('2'));
      // The same notification resent, which is what a missing `1|OK`
      // would cause: one period, not two.
      await postWebhook('/api/webhook/ecpay/period', gwsrlessRenewal('2'));
      expect(await subscriptionsOf(userId)).toHaveLength(1);

      // The next period, distinguishable only by the count.
      await postWebhook('/api/webhook/ecpay/period', gwsrlessRenewal('3'));
      expect(await subscriptionsOf(userId)).toHaveLength(2);
    });

    // ECPay does not retry inside the period: the charge waits for the
    // next scheduled one, and they give up after six failures in all.
    // Revoking on the first failure would cut short days already paid for.
    it('leaves an active agreement and its entitlement alone when a renewal fails', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });
      await getDb().insert(userSubscriptionTable).values({
        userId,
        plan: 'monthly',
        status: 'active',
        currentPeriodStart: new Date(Date.now() - 25 * DAY_MS),
        currentPeriodEnd: new Date(Date.now() + 2 * DAY_MS),
        createdAt: new Date(),
      });

      const res = await postWebhook(
        '/api/webhook/ecpay/period',
        notification({
          MerchantID: '3002607',
          MerchantTradeNo: 'CSTEST1',
          RtnCode: '10100058',
          RtnMsg: '授權失敗',
          Amount: '199',
          gwsr: '3001',
        })
      );
      expect(res.status).toBe(200);

      const subs = await subscriptionsOf(userId);
      expect(subs).toHaveLength(1);
      expect(subs[0].status).toBe('active');

      const [order] = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.userId, userId));
      expect(order.status).toBe('active');
    });
  });

  describe('POST /api/subscription/cancel', () => {
    it('stops the agreement but keeps access to the end of the paid period', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });
      const end = new Date(Date.now() + 10 * DAY_MS);
      await getDb().insert(userSubscriptionTable).values({
        userId,
        plan: 'monthly',
        status: 'active',
        currentPeriodStart: new Date(Date.now() - 20 * DAY_MS),
        currentPeriodEnd: end,
        createdAt: new Date(),
      });
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      const res = await app.request('/api/subscription/cancel', { method: 'POST' });
      expect(res.status).toBe(200);
      expect(vi.mocked(cancelPeriodOrder)).toHaveBeenCalledWith('CSTEST1');
      // Auto-renew is off, so /me reports inactive straight away.
      expect(await res.json()).toMatchObject({ active: false });

      const subs = await subscriptionsOf(userId);
      expect(subs[0].status).toBe('cancelled');
      // The period itself is untouched: still paid for, still in the future.
      expect(subs[0].currentPeriodEnd.getTime()).toBe(end.getTime());

      const [order] = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.userId, userId));
      expect(order.status).toBe('cancelled');
      expect(order.cancelledAt).not.toBeNull();
    });

    it('changes nothing when ECPay refuses, rather than claiming success', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);
      vi.mocked(cancelPeriodOrder).mockRejectedValue(new Error('ECPay said no'));

      const res = await app.request('/api/subscription/cancel', { method: 'POST' });
      expect(res.status).toBe(500);

      const [order] = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.userId, userId));
      expect(order.status).toBe('active');
    });

    /**
     * The other direction, which is just as important: an agreement ECPay
     * has already stopped must still leave `active`.
     *
     * ECPay ends an agreement itself once ExecTimes runs out and then
     * refuses a Cancel for it. While that refusal threw, the cancel
     * button answered 502 every time and the row could never leave
     * `active` -- which also blocks every purchase, because checkout
     * refuses a second kind of access while an agreement is live. The
     * account had no way forward at all.
     */
    it('cancels locally when ECPay has already stopped the agreement', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });
      await getDb().insert(userSubscriptionTable).values({
        userId,
        plan: 'monthly',
        status: 'active',
        currentPeriodStart: new Date(Date.now() - 20 * DAY_MS),
        currentPeriodEnd: new Date(Date.now() + 2 * DAY_MS),
        createdAt: new Date(),
      });
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);
      vi.mocked(cancelPeriodOrder).mockResolvedValue('alreadyStopped');

      const res = await app.request('/api/subscription/cancel', { method: 'POST' });
      expect(res.status).toBe(200);
      expect(await res.json()).toMatchObject({ autoRenew: false });

      const [order] = await getDb()
        .select()
        .from(paymentOrderTable)
        .where(eq(paymentOrderTable.userId, userId));
      expect(order.status).toBe('cancelled');
      expect(order.cancelledAt).not.toBeNull();
      // Entitlement is untouched, exactly as after a cancel ECPay
      // performed: the days paid for are still paid for.
      expect((await subscriptionsOf(userId))[0].currentPeriodEnd.getTime()).toBeGreaterThan(
        Date.now()
      );
    });

    // A subscription granted by hand has no agreement behind it, and
    // "stop renewing me" is already true.
    it('succeeds for a user with no payment order at all', async () => {
      const userId = await seedUser();
      await getDb().insert(userSubscriptionTable).values({
        userId,
        plan: 'monthly',
        status: 'active',
        currentPeriodStart: new Date(Date.now() - DAY_MS),
        currentPeriodEnd: new Date(Date.now() + 10 * DAY_MS),
        createdAt: new Date(),
      });
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      const res = await app.request('/api/subscription/cancel', { method: 'POST' });
      expect(res.status).toBe(200);
      expect(vi.mocked(cancelPeriodOrder)).not.toHaveBeenCalled();
      expect((await subscriptionsOf(userId))[0].status).toBe('cancelled');
    });

    /**
     * The same schema GET /me answers with, checked on this route too:
     * the two reporting the same shape differently is exactly what one
     * description per response is for.
     */
    it('sends exactly what the OpenAPI document describes', async () => {
      const userId = await seedUser();
      await seedOrder(userId, { status: 'active' });
      vi.mocked(verifyIdTokenUid).mockResolvedValue(FIXTURE_UID);

      const body: unknown = await (
        await app.request('/api/subscription/cancel', { method: 'POST' })
      ).json();

      const parsed = subscriptionStatusSchema.safeParse(body);
      expect(parsed.error?.issues ?? []).toEqual([]);
      expect(parsed.success).toBe(true);
      expect(Object.keys(body as object).sort()).toEqual([
        'active',
        'autoRenew',
        'entitled',
        'expiresAt',
        'nextChargeAt',
        'plan',
      ]);
      // Nothing is scheduled any more, which is what the caller just
      // asked for. The days already paid for are expiresAt's business.
      expect(body).toMatchObject({ autoRenew: false, nextChargeAt: null });
    });
  });

  describe('GET /api/info/plans', () => {
    type PlanInfo = {
      kind: string;
      code: string;
      amount: number;
      periodType?: string;
      frequency?: number;
      days?: number;
    };

    it('is readable without signing in, since the pricing page is', async () => {
      const res = await app.request('/api/info/plans');
      expect(res.status).toBe(200);
      const plans = (await res.json()) as PlanInfo[];
      // testDaily is here too: it is offered while ECPAY_MODE is not
      // 'production', and beforeEach clears that variable. The next case
      // pins that it is the only difference between the two modes.
      expect(plans.map((p) => p.code)).toEqual([
        'monthly',
        'days30',
        'days90',
        'days365',
        'testDaily',
      ]);
    });

    it('stops listing the test-only plan once ECPay is in production', async () => {
      // The catalog and checkout share one rule, so a plan that vanishes
      // here is also one checkout refuses -- see the 404 case above.
      process.env.ECPAY_MODE = 'production';
      const plans = (await (await app.request('/api/info/plans')).json()) as PlanInfo[];
      expect(plans.map((p) => p.code)).toEqual(['monthly', 'days30', 'days90', 'days365']);
    });

    it('states the amount for every plan, since the client renders no price of its own', async () => {
      // The whole reason this endpoint exists: a price shown in one place
      // and signed in another is a bug that charges a real card the wrong
      // number.
      const plans = (await (await app.request('/api/info/plans')).json()) as PlanInfo[];
      expect(plans.find((p) => p.code === 'monthly')?.amount).toBe(179);
      expect(plans.find((p) => p.code === 'days30')?.amount).toBe(199);
      expect(plans.find((p) => p.code === 'days90')?.amount).toBe(549);
      expect(plans.find((p) => p.code === 'days365')?.amount).toBe(1999);
    });

    it('describes the two kinds differently, so the client need not guess', async () => {
      // A recurring plan is "charged every N periods, indefinitely"; a day
      // pass is "N days, once". There is no periodType that honestly
      // describes the second -- 'D' with frequency 30 reads as "charged
      // every 30 days", which is exactly what it is not.
      const plans = (await (await app.request('/api/info/plans')).json()) as PlanInfo[];

      const monthly = plans.find((p) => p.code === 'monthly')!;
      expect(monthly).toMatchObject({ kind: 'recurring', periodType: 'M', frequency: 1 });
      expect(monthly.days).toBeUndefined();

      const pass = plans.find((p) => p.code === 'days90')!;
      expect(pass).toMatchObject({ kind: 'dayPass', days: 90 });
      expect(pass.periodType).toBeUndefined();
    });

    it('sends exactly what the OpenAPI document describes', async () => {
      const body: unknown = await (await app.request('/api/info/plans')).json();

      const parsed = getInfoPlansResponseSchema.safeParse(body);
      expect(parsed.error?.issues ?? []).toEqual([]);
      expect(parsed.success).toBe(true);

      // Per kind, because the document describes the two separately:
      // a discriminated union, not one shape with optional fields.
      const byCode = new Map((body as { code: string }[]).map((plan) => [plan.code, plan]));
      expect(Object.keys(byCode.get('monthly')!).sort()).toEqual([
        'amount',
        'code',
        'frequency',
        'kind',
        'periodType',
      ]);
      expect(Object.keys(byCode.get('days90')!).sort()).toEqual([
        'amount',
        'code',
        'days',
        'kind',
      ]);
    });
  });
});
