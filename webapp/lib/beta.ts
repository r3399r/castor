/**
 * Beta mode: the paid features are open to everyone, and nothing is for
 * sale yet.
 *
 * Set by `NEXT_PUBLIC_BETA_MODE` in `webapp/.env`, which the deploy
 * workflows generate (.github/workflows/dev.yml and prod.yml). `next
 * build` inlines it, and the webapp is a static export -- so this is a
 * **build-time** value, and flipping it needs a webapp deploy, not just
 * an environment change.
 *
 * Anything that is not exactly the string `'true'` is off, so a missing
 * or misspelled variable leaves the paywall standing rather than opening
 * it. That is the safe direction for a flag whose failure mode is giving
 * things away.
 *
 * A function rather than a module constant so a test can set
 * `process.env` without resetting the module registry; webpack replaces
 * the member expression either way.
 *
 * **This flag has a backend twin**, `BETA_MODE` in the API Lambda
 * (`backend_new/src/lib/beta.ts`), and the two are set in different
 * places -- here in the workflow's `.env`, there in CloudFormation. They
 * are meant to move together; AGENTS.md records what each disagreement
 * looks like. In short: this one alone unlocks UI whose requests then
 * answer 403 SUBSCRIPTION_REQUIRED, and `/analysis` is where that shows,
 * because its locked state is drawn from the 403 rather than from this
 * flag.
 */
export function isBetaMode(): boolean {
  return process.env.NEXT_PUBLIC_BETA_MODE === 'true'
}

/**
 * Entitlement as a gated block should read it.
 *
 * Three values, not two, and the third is the one that matters:
 *
 *   true  -- show the paid version
 *   false -- show the locked version
 *   null  -- not known yet; show neither
 *
 * `null` exists because AuthContext's `subscription` is null until
 * POST /user/sync answers, and "not known yet" is not "not subscribed":
 * a block that collapses the two flashes its locked state at a
 * subscriber on every page load. Under beta mode there is nothing to
 * wait for, so this answers true immediately.
 *
 * No screen reads `subscription.entitled` itself: one that did would
 * keep its paywall through beta, which is exactly the bug this function
 * exists to prevent. Two deliberate exceptions, and both have a name
 * rather than a raw field read:
 *
 *   `/analysis` draws its locked state from the endpoint's own 403,
 *     which is a better source of truth than this flag.
 *   the VIP egg uses resolveSubscriberOnly below, because beta does not
 *     include it.
 */
export function resolveEntitlement(
  subscription: { entitled: boolean } | null,
): boolean | null {
  if (isBetaMode()) return true
  if (subscription === null) return null
  return subscription.entitled
}

/**
 * Paid access that beta does **not** grant: a real, bought subscription.
 *
 * The VIP egg is the one paid feature beta leaves closed, so it asks
 * this instead of resolveEntitlement. Under beta that egg is also one of
 * the ones beta does not sell, and `BoxClient` shows it disabled on the
 * server's own `betaLocked` rather than on this -- it was hidden from
 * the store and the collection outright until 2026-12-01. So this
 * answers for the egg outside beta, and for someone who already owned it
 * when the flag went on.
 *
 * `POST /store/redeem` enforces the same thing and is the actual gate:
 * the egg's `category_id` is NULL, which is what lets its owner direct
 * a real donation to any category, so points plus a crafted POST must
 * not be enough. A function here rather than `subscription?.entitled`
 * at the call site so the rule has one definition and one reason
 * written down.
 */
export function resolveSubscriberOnly(
  subscription: { entitled: boolean } | null,
): boolean | null {
  if (subscription === null) return null
  return subscription.entitled
}

/**
 * Whether this user may draw questions and answer them.
 *
 * The closed-beta invite list, as a gated screen should read it. Same
 * three-state contract as `resolveEntitlement` above and for the same
 * reason -- `null` is "not known yet", because `user.beta` arrives with
 * the POST /user/sync response and a screen that treated null as
 * "locked" would flash the invite notice at an invited user on every
 * page load.
 *
 * `true` outside beta without waiting for sync: the column is not
 * enforced then, so there is nothing to wait for. That direction
 * matters more than it looks -- the opposite phrasing would lock
 * everyone out of practice the moment beta ended, which is the failure
 * `hasPracticeAccess` in `backend_new/src/lib/beta.ts` exists to avoid
 * on the server. The two must agree; if this one is wrong the screen
 * and the 403 disagree, which is the mismatch AGENTS.md describes.
 *
 * Note that beta is the *opposite* way round for practice and for the
 * paid features: beta opens everything in `resolveEntitlement` to
 * everyone and closes practice to all but the list. A screen that needs
 * both asks both.
 */
export function resolvePracticeAccess(
  user: { beta: boolean } | null,
): boolean | null {
  if (!isBetaMode()) return true
  if (user === null) return null
  return user.beta
}
