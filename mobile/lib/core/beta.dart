import '../config/env.dart';

/// Beta mode: the paid features are open to everyone, and nothing is for
/// sale yet.
///
/// The port of `webapp/lib/beta.ts`, function for function and with the
/// same three-state contracts. Those contracts are the whole reason this is
/// a file of functions rather than three field reads at the call sites, so
/// the reasons are kept here rather than summarised.
///
/// `Env.betaMode` is the twin of `NEXT_PUBLIC_BETA_MODE`; it is a
/// `--dart-define`, so it is a **build-time** value here too and flipping it
/// needs a rebuild. Anything that is not exactly `'true'` is off, so a
/// missing define leaves the paywall standing rather than opening it -- the
/// safe direction for a flag whose failure mode is giving things away.
///
/// Both halves also have a backend twin, `BETA_MODE` in the API Lambda, and
/// the two are set in different places. They are meant to move together;
/// AGENTS.md records what each disagreement looks like. In short: this one
/// alone unlocks UI whose requests then answer 403 SUBSCRIPTION_REQUIRED,
/// and `/analysis` is where that shows, because its locked state is drawn
/// from the 403 rather than from this flag.
bool isBetaMode() => Env.betaMode;

/// Entitlement as a gated block should read it.
///
/// Three values, not two, and the third is the one that matters:
///
///   * `true`  -- show the paid version
///   * `false` -- show the locked version
///   * `null`  -- not known yet; show neither
///
/// `null` exists because `AuthController.subscription` is null until
/// `POST /user/sync` answers, and "not known yet" is not "not subscribed": a
/// block that collapses the two flashes its locked state at a subscriber on
/// every launch. Under beta mode there is nothing to wait for, so this
/// answers true immediately.
///
/// No screen reads `subscription.entitled` itself: one that did would keep
/// its paywall through beta, which is exactly the bug this function exists
/// to prevent. Two deliberate exceptions, and both have a name rather than
/// a raw field read: `/analysis` draws its locked state from the endpoint's
/// own 403, which is a better source of truth than this flag, and the VIP
/// egg uses [resolveSubscriberOnly] below, because beta does not include it.
bool? resolveEntitlement(({bool entitled})? subscription) {
  if (isBetaMode()) return true;
  if (subscription == null) return null;
  return subscription.entitled;
}

/// Paid access that beta does **not** grant: a real, bought subscription.
///
/// The VIP egg is the one paid feature beta leaves closed, so it asks this
/// instead of [resolveEntitlement]. Under beta that egg is also one of the
/// ones beta does not sell, and the box screen shows it disabled on the
/// server's own `betaLocked` rather than on this -- so this answers for the
/// egg outside beta, and for someone who already owned it when the flag
/// went on.
///
/// `POST /store/redeem` enforces the same thing and is the actual gate: the
/// egg's `category_id` is NULL, which is what lets its owner direct a real
/// donation to any category, so points plus a crafted POST must not be
/// enough.
bool? resolveSubscriberOnly(({bool entitled})? subscription) {
  if (subscription == null) return null;
  return subscription.entitled;
}

/// Whether this user may draw questions and answer them.
///
/// The closed-beta invite list, as a gated screen should read it. Same
/// three-state contract as [resolveEntitlement] and for the same reason --
/// `null` is "not known yet", because `user.beta` arrives with the
/// `POST /user/sync` response and a screen that treated null as "locked"
/// would flash the invite notice at an invited user on every launch.
///
/// `true` outside beta without waiting for sync: the column is not enforced
/// then, so there is nothing to wait for. That direction matters more than
/// it looks -- the opposite phrasing would lock everyone out of practice the
/// moment beta ended, which is the failure `hasPracticeAccess` in
/// `backend_new/src/lib/beta.ts` exists to avoid on the server. The two must
/// agree; if this one is wrong the screen and the 403 disagree.
///
/// Note that beta is the *opposite* way round for practice and for the paid
/// features: beta opens everything in [resolveEntitlement] to everyone and
/// closes practice to all but the list. A screen that needs both asks both.
bool? resolvePracticeAccess(({bool beta})? user) {
  if (!isBetaMode()) return true;
  if (user == null) return null;
  return user.beta;
}
