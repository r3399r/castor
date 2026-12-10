import { describe, expect, it } from 'vitest'
import type { GetSubscriptionHistoryResponse, SubscriptionStatus } from '@/types/api'
import {
  deriveSubscriptionView,
  formatPlanPrice,
  formatTaiwanDate,
  getSubscriptionPlan,
  isDayPassPlanCode,
  planDisplayLabel,
  planName,
  planOffer,
  subscriptionPlans,
} from './subscription'
import type { SubscriptionView } from './subscription'

const status = (over: Partial<SubscriptionStatus> = {}): SubscriptionStatus => ({
  active: false,
  plan: null,
  expiresAt: null,
  entitled: false,
  autoRenew: false,
  nextChargeAt: null,
  ...over,
})

type HistoryItem = GetSubscriptionHistoryResponse[number]

const period = (over: Partial<HistoryItem> = {}): HistoryItem => ({
  id: 1,
  plan: 'monthly',
  status: 'active',
  currentPeriodStart: '2026-10-01T00:00:00.000Z',
  currentPeriodEnd: '2026-11-01T00:00:00.000Z',
  ...over,
})

const future = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString()
const charge = new Date(Date.now() + 4 * 24 * 60 * 60 * 1000).toISOString()
const past = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString()

describe('getSubscriptionPlan', () => {
  it('finds a plan by its stored code', () => {
    expect(getSubscriptionPlan('monthly')?.kind).toBe('recurring')
    expect(getSubscriptionPlan('days90')?.kind).toBe('dayPass')
  })

  it('returns undefined for a retired or unknown code', () => {
    // `annual` was retired on 2026-11-10. Production never stored one,
    // but a code the catalog does not have is not hypothetical -- `grant`
    // is one -- so every caller has to tolerate this.
    expect(getSubscriptionPlan('annual')).toBeUndefined()
    expect(getSubscriptionPlan('whatever-ships-next')).toBeUndefined()
    expect(getSubscriptionPlan(null)).toBeUndefined()
    expect(getSubscriptionPlan(undefined)).toBeUndefined()
  })
})

describe('isDayPassPlanCode', () => {
  it('is true only for the passes', () => {
    expect(isDayPassPlanCode('days30')).toBe(true)
    expect(isDayPassPlanCode('days365')).toBe(true)
    expect(isDayPassPlanCode('monthly')).toBe(false)
  })

  it('treats an unknown code as not a pass', () => {
    // Saying 不會自動續訂 about an agreement we cannot see would be a
    // promise with no basis.
    expect(isDayPassPlanCode('annual')).toBe(false)
    expect(isDayPassPlanCode(null)).toBe(false)
  })
})

describe('formatPlanPrice', () => {
  const monthly = subscriptionPlans[0]
  const days365 = subscriptionPlans[3]

  it('quotes the price in the plan period', () => {
    expect(formatPlanPrice(monthly, 179)).toBe('NT$179／月')
    expect(formatPlanPrice(days365, 1_999)).toBe('NT$1,999／365 天')
  })

  it('shows the period alone until the price has loaded', () => {
    // Never a guessed number: the amount is signed into the order
    // server-side, so a placeholder here could contradict the charge.
    expect(formatPlanPrice(monthly, null)).toBe('／月')
    expect(formatPlanPrice(monthly, undefined)).toBe('／月')
  })

  it('shows a free period as NT$0 rather than as unknown', () => {
    expect(formatPlanPrice(monthly, 0)).toBe('NT$0／月')
  })
})

describe('planDisplayLabel', () => {
  it('names a plan on sale with its price', () => {
    expect(planDisplayLabel('monthly', 179)).toBe('月繳訂閱 · NT$179／月')
    expect(planDisplayLabel('days90', 549)).toBe('90 天 · NT$549／90 天')
  })

  it('names a hand grant with no price at all', () => {
    // Not 「贈送訂閱 · ／月」 and certainly not NT$179: nobody is being
    // charged, and there is no period to quote a rate in. A grant was
    // stored as `monthly` until 2026-12-11, which is exactly how the
    // card came to advertise a price to someone who had paid nothing.
    expect(planDisplayLabel('grant', undefined)).toBe('贈送訂閱')
    // An amount cannot arrive for it -- the code is not in /info/plans --
    // but if one did, it is still not a price for this.
    expect(planDisplayLabel('grant', 179)).toBe('贈送訂閱')
  })

  it('gives a name with no price for the not-for-sale codes', () => {
    // `/subscription`'s current summary has no amounts and never printed
    // a price on that line, so it needs the name alone. It read
    // 「目前使用：grant」 until planName existed.
    expect(planName('grant')).toBe('贈送訂閱')
    expect(planName('monthly')).toBe('月繳訂閱')
    expect(planName('annual')).toBeUndefined()
    expect(planName(null)).toBeUndefined()
  })

  it('falls back to the code itself for a plan neither list knows', () => {
    // Nothing in the database reaches this branch today; `annual`,
    // retired 2026-11-10, is what it was written for. Ugly on purpose: a
    // stored period must still render, and inventing a name for a plan we
    // no longer define would be a guess on screen.
    expect(planDisplayLabel('annual', undefined)).toBe('目前方案 · annual')
    expect(planDisplayLabel(null, undefined)).toBe('目前方案 · -')
  })

  it('shows the period alone for a sale plan whose price has not loaded', () => {
    expect(planDisplayLabel('monthly', null)).toBe('月繳訂閱 · ／月')
  })
})

describe('the plan catalog', () => {
  it('does not offer the hand-grant code for sale', () => {
    // The page renders one buyable card per entry, so a code in here is
    // an offer. The grant's label lives in the not-for-sale list
    // instead, which is what planDisplayLabel reads.
    expect(subscriptionPlans.map((plan) => plan.code)).not.toContain('grant')
  })

  it('has unique codes', () => {
    const codes = subscriptionPlans.map((plan) => plan.code)
    expect(new Set(codes).size).toBe(codes.length)
  })

  it('recommends exactly one plan', () => {
    expect(subscriptionPlans.filter((plan) => plan.recommended)).toHaveLength(1)
  })

  it('gives a renewal label only to what actually renews', () => {
    for (const plan of subscriptionPlans) {
      if (plan.kind === 'dayPass') expect(plan.renewalLabel, plan.code).toBeUndefined()
      else expect(plan.renewalLabel, plan.code).toBeDefined()
    }
  })
})

describe('formatTaiwanDate', () => {
  it('reads an ISO timestamp in Taipei time', () => {
    // 16:30Z is already the next day in Taipei (+08:00); a browser in
    // another zone must not render the day before.
    expect(formatTaiwanDate('2026-11-13T16:30:00.000Z')).toBe('2026/11/14')
    expect(formatTaiwanDate('2026-11-13T15:59:00.000Z')).toBe('2026/11/13')
  })

  it('accepts a Date as well as a string', () => {
    expect(formatTaiwanDate(new Date('2026-01-05T04:00:00.000Z'))).toBe('2026/01/05')
  })

  it('says 日期待確認 rather than Invalid Date', () => {
    expect(formatTaiwanDate('not a date')).toBe('日期待確認')
    expect(formatTaiwanDate('')).toBe('日期待確認')
    expect(formatTaiwanDate(new Date(Number.NaN))).toBe('日期待確認')
  })
})

/**
 * The split this function exists for: having access and being charged
 * again are different facts. Reading `active` as both told day-pass
 * buyers their one-off purchase renewed every month, and offered them a
 * cancel button that reported success while stopping nothing.
 */
describe('deriveSubscriptionView', () => {
  it('is active when a live agreement will charge again', () => {
    const view = deriveSubscriptionView(
      status({
        active: true,
        plan: 'monthly',
        expiresAt: future,
        autoRenew: true,
        nextChargeAt: charge,
      }),
      []
    )
    expect(view).toEqual({
      kind: 'active',
      planCode: 'monthly',
      entitlementEndsAt: future,
      nextChargeAt: charge,
    })
  })

  /**
   * The two dates are different facts and the view keeps them apart.
   *
   * `expiresAt` has the server's three-day renewal grace in it, so the
   * cards that printed it as 「下一次扣款日」 were three days late on
   * every plan -- invisible on a monthly period, and a charge four days
   * out on the one-day test plan, which is how it was noticed.
   */
  it('carries the charge date separately from the entitlement date', () => {
    const view = deriveSubscriptionView(
      status({
        active: true,
        plan: 'monthly',
        expiresAt: future,
        autoRenew: true,
        nextChargeAt: charge,
      }),
      []
    )
    expect(view.kind === 'active' && view.nextChargeAt).toBe(charge)
    expect(view.kind === 'active' && view.entitlementEndsAt).not.toBe(charge)
  })

  it('passes a withheld charge date through as null', () => {
    // The hours after buying a pass as a subscriber: the agreement will
    // charge again, but the period on file is the pass and has no
    // billing date in it. The card renders no date at all there.
    const view = deriveSubscriptionView(
      status({ active: true, plan: 'days30', expiresAt: future, autoRenew: true }),
      []
    )
    expect(view.kind === 'active' && view.nextChargeAt).toBeNull()
  })

  it('is unmanaged when access is paid for but nothing renews', () => {
    const view = deriveSubscriptionView(
      status({ active: true, plan: 'days30', expiresAt: future, autoRenew: false }),
      []
    )
    expect(view.kind).toBe('unmanaged')
  })

  it('reads autoRenew, not the plan code, for that fork', () => {
    // For the hours between buying a pass as a subscriber and housekeep
    // cancelling the superseded agreement, the current plan is a pass
    // while the card is still going to be charged.
    const view = deriveSubscriptionView(
      status({ active: true, plan: 'days30', expiresAt: future, autoRenew: true }),
      []
    )
    expect(view.kind).toBe('active')
  })

  it('is free when there is no current period and no history', () => {
    expect(deriveSubscriptionView(status(), [])).toEqual({
      kind: 'free',
      previousExpired: false,
    })
  })

  it('falls through to history when active arrives without a plan or an end', () => {
    // Both fields are nullable in the response, and a half-populated
    // status must not become an `active` view with planCode null.
    expect(deriveSubscriptionView(status({ active: true }), []).kind).toBe('free')
    expect(
      deriveSubscriptionView(status({ active: true, plan: 'monthly' }), []).kind
    ).toBe('free')
  })

  it('reports a declined renewal as payment_failed', () => {
    const view = deriveSubscriptionView(status(), [
      period({ plan: 'monthly', status: 'past_due' }),
    ])
    expect(view).toEqual({
      kind: 'payment_failed',
      planCode: 'monthly',
      entitlementActive: false,
    })
  })

  it('keeps access for a cancelled agreement until its period ends', () => {
    const view = deriveSubscriptionView(status(), [
      period({ plan: 'monthly', status: 'cancelled', currentPeriodEnd: future }),
    ])
    expect(view).toEqual({
      kind: 'cancelled',
      planCode: 'monthly',
      entitlementEndsAt: future,
      entitlementActive: true,
    })
  })

  it('calls a cancelled pass unmanaged, because it had no renewal to cancel', () => {
    const view = deriveSubscriptionView(status(), [
      period({ plan: 'days90', status: 'cancelled', currentPeriodEnd: future }),
    ])
    expect(view.kind).toBe('unmanaged')
  })

  it('is expired once a cancelled period has run out', () => {
    const view = deriveSubscriptionView(status(), [
      period({ plan: 'monthly', status: 'cancelled', currentPeriodEnd: past }),
    ])
    expect(view).toEqual({ kind: 'expired', planCode: 'monthly' })
  })

  it('is expired for a lapsed period', () => {
    const view = deriveSubscriptionView(status(), [
      period({ plan: 'days30', status: 'expired', currentPeriodEnd: past }),
    ])
    expect(view).toEqual({ kind: 'expired', planCode: 'days30' })
  })

  it('reads only the newest period', () => {
    // The response is newest-first; an older row must not override it.
    const view = deriveSubscriptionView(status(), [
      period({ id: 2, plan: 'days30', status: 'expired', currentPeriodEnd: past }),
      period({ id: 1, plan: 'monthly', status: 'cancelled', currentPeriodEnd: future }),
    ])
    expect(view).toEqual({ kind: 'expired', planCode: 'days30' })
  })
})

describe('planOffer', () => {
  const monthly = getSubscriptionPlan('monthly')!
  const pass = getSubscriptionPlan('days90')!
  const endsAt = new Date(Date.now() + 10 * 24 * 60 * 60 * 1000).toISOString()

  const free: SubscriptionView = { kind: 'free', previousExpired: false }
  const active: SubscriptionView = {
    kind: 'active',
    planCode: 'monthly',
    entitlementEndsAt: endsAt,
    nextChargeAt: endsAt,
  }
  const passHolder: SubscriptionView = {
    kind: 'unmanaged',
    planCode: 'days90',
    entitlementEndsAt: endsAt,
  }
  const cancelled: SubscriptionView = {
    kind: 'cancelled',
    planCode: 'monthly',
    entitlementEndsAt: endsAt,
    entitlementActive: true,
  }

  it('offers everything to someone with no paid access', () => {
    expect(planOffer(free, monthly)).toEqual({ allowed: true, action: 'buy' })
    expect(planOffer(free, pass)).toEqual({ allowed: true, action: 'buy' })
    expect(planOffer({ kind: 'expired', planCode: 'days30' }, monthly)).toEqual({
      allowed: true,
      action: 'buy',
    })
  })

  it('lets a pass holder buy more days but not an agreement', () => {
    expect(planOffer(passHolder, pass)).toEqual({ allowed: true, action: 'buy' })
    expect(planOffer(passHolder, monthly)).toEqual({ allowed: false, reason: 'entitled' })
  })

  it('offers an auto-renewing subscriber nothing but cancelling', () => {
    expect(planOffer(active, monthly)).toEqual({ allowed: false, reason: 'entitled' })
    // The one that used to be allowed, and the reason the whole rule
    // exists: it left the user paying monthly for days they had just
    // bought outright, until housekeep noticed overnight.
    expect(planOffer(active, pass)).toEqual({ allowed: false, reason: 'autoRenewLive' })
  })

  it('treats a cancelled subscriber as a pass holder, plus resuming', () => {
    expect(planOffer(cancelled, pass)).toEqual({ allowed: true, action: 'buy' })
    expect(planOffer(cancelled, monthly)).toEqual({ allowed: true, action: 'resume' })
  })

  it('only resumes the plan that is actually paid for', () => {
    // A pass period can read `cancelled` too, and resuming it as a
    // monthly agreement would be a different purchase entirely.
    const cancelledPass: SubscriptionView = {
      kind: 'cancelled',
      planCode: 'days30',
      entitlementEndsAt: endsAt,
      entitlementActive: true,
    }
    expect(planOffer(cancelledPass, monthly)).toEqual({ allowed: false, reason: 'entitled' })
  })

  it('offers nothing while a renewal has failed', () => {
    const failed: SubscriptionView = {
      kind: 'payment_failed',
      planCode: 'monthly',
      entitlementActive: false,
    }
    expect(planOffer(failed, monthly)).toEqual({ allowed: false, reason: 'paymentFailed' })
    expect(planOffer(failed, pass)).toEqual({ allowed: false, reason: 'paymentFailed' })
  })
})
