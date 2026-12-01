/**
 * Beta mode: every paid feature is open to every signed-in user.
 *
 * Set by `BETA_MODE` in the API Lambda's environment (see
 * aws/cloudformation/template.yaml). Anything that is not exactly the
 * string `'true'` is off, matching how src/lib/ecpay.ts reads
 * ECPAY_MODE -- an unset or misspelled variable leaves the paywall
 * standing rather than opening it, which is the safe direction for a
 * flag whose failure mode is giving things away.
 *
 * Read through this function rather than a module constant: the value
 * is read per call, so a test can set it with process.env and does not
 * have to reset the module registry.
 *
 * **This flag has a frontend twin**, `NEXT_PUBLIC_BETA_MODE` in
 * `webapp/`, and the two are set independently -- one in CloudFormation,
 * one in the deploy workflow's generated `.env`. They are meant to move
 * together, and AGENTS.md records what each disagreement looks like. The
 * short version: this one alone means the UI still shows locked states
 * for features the server would now allow; the frontend one alone means
 * unlocked UI whose requests answer 403 SUBSCRIPTION_REQUIRED.
 *
 * What this deliberately does **not** touch:
 *
 *   - `GET /subscription/me`, `/history` and `POST /user/sync` keep
 *     reporting what the database actually holds. They answer "what has
 *     this user bought", which beta does not change; faking `entitled`
 *     there would make the admin user table and the /user subscription
 *     card describe a subscription that does not exist, and would
 *     survive beta as wrong history.
 *   - `POST /payment/checkout`. Beta closes the subscription page, so
 *     nothing reaches it; the gate on charging a card stays ECPAY_MODE.
 */
export const isBetaMode = (): boolean => process.env.BETA_MODE === 'true';

/**
 * The eggs beta actually sells, by `guardian.code`.
 *
 * Beta shows the whole shelf and sells a few of it: every other egg is
 * rendered with its button disabled rather than hidden, because an egg
 * missing from the store reads as a bug while a locked one reads as a
 * roadmap. `isBetaLocked` below is what both halves ask.
 *
 * **Each code listed needs an active charity organisation under its
 * category**, or its owner reaches LV5 and finds "這個類別目前沒有可指定
 * 的組織" with no way to pick another -- only the VIP egg may change
 * category. That is the one check this list cannot make for itself;
 * confirm it against /admin's organisation page per category before
 * adding a code.
 *
 * Keyed by `code`, which `store.ts`'s paywall deliberately stopped being
 * on 2026-11-21 -- and for the opposite reason, which is the point. That
 * comparison gave something away when a code was renamed; this one takes
 * something away: a code not in this list is locked, so a rename, a typo
 * or a brand-new egg all fail closed. It is also meant to be deleted
 * with beta rather than leave a column behind.
 *
 * `readonly string[]` and not a tuple of literals: this is matched
 * against whatever `code` the database holds, not against a union the
 * frontend shares.
 */
export const BETA_SALE_SPECIES_CODES: readonly string[] = ['cat', 'bird', 'deer'];

/**
 * Whether this species is on the shelf but not for sale.
 *
 * Always false outside beta, so no caller needs its own `isBetaMode()`
 * beside this one -- GET /store/species reports it per row and POST
 * /store/redeem refuses on it, which is what keeps the card and the
 * server from disagreeing.
 */
export const isBetaLocked = (code: string): boolean =>
  isBetaMode() && !BETA_SALE_SPECIES_CODES.includes(code);
