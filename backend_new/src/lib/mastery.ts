/**
 * How a user's per-concept mastery (0-10) is computed from the running
 * sums stored on `user_concept_stat`.
 *
 * This file is the single definition of the formula. POST /reply writes
 * it (the only writer of `user_concept_stat.mastery`), GET
 * /question/adaptive reads the prior below to decide what to serve
 * someone with no row yet. See SELECTION.md ("mastery 從哪裡來") for
 * what the sampling does with this number, ANALYSIS.md for what the
 * user is shown, and "Recomputing stored rows" at the end of this
 * comment before changing the formula at all.
 *
 * ## Shape
 *
 * Mastery is an *estimate of skill*, shrunk toward a prior by how much
 * evidence there is for it:
 *
 *     recent  = (weighted_sum + Kr x accuracy) / (decay_sum + Kr)
 *     skill   = 0.625 x accuracy + 0.375 x recent
 *     w       = n / (n + MASTERY_PRIOR_ATTEMPTS)
 *     mastery = w x skill + (1 - w) x MASTERY_PRIOR
 *
 * `skill` is what the answers say, on the same 0-10 scale as
 * `question.difficulty`; `w` is how much that is believed. Both inputs
 * are already 0-10 (scores are 0-10), and the two weights sum to 1, so
 * `skill` spans the full scale and the prior can be reached from either
 * side.
 *
 * ## Why this replaced `0.2 x exposure` (2026-12-10)
 *
 * Until this date the third term was *exposure* -- a log curve on the
 * attempt count, saturating at 10 after 20 attempts -- added as its own
 * 0.2-weighted component:
 *
 *     mastery = 0.5 x accuracy + 0.3 x recent + 0.2 x exposure
 *
 * That made "how much you have practised" a *component of* skill rather
 * than the confidence in it, with three consequences, all of which this
 * form fixes at once:
 *
 *  1. The first correct answer jumped mastery to 8.455 of 10. One
 *     question is not evidence of near-mastery, and adaptive selection
 *     reads this number to choose the next one.
 *  2. Answering 20 questions *wrong* raised mastery to 2.0, because the
 *     exposure term only ever grows. Mastery went up for being bad at
 *     something, repeatedly. The shrinkage form instead decays from the
 *     prior toward the (low) measured skill: 20 wrong answers now land
 *     at 0.4.
 *  3. A practised user's mastery settled at roughly `0.8a + 2` for true
 *     ability `a` -- systematically ~2 points high, which is why
 *     POINTS.md's payout tables had an "exposure 校正" column. That
 *     column was a correction for this formula, and the open question
 *     it recorded ("`0.2 x exposure` 算不算實力") is what this answers.
 *
 * The accuracy:recent ratio is deliberately unchanged -- 0.5:0.3 is
 * 0.625:0.375 renormalised, so this change moves *only* the
 * evidence-vs-belief split and nothing else. Changing both at once
 * would make the payout shift impossible to attribute.
 *
 * ## The two constants are product decisions, not tuning noise
 *
 * `MASTERY_PRIOR` is "how hard a question a newcomer is assumed to be
 * able to handle" -- adaptive selection brackets its candidates around
 * mastery, so this literally picks the difficulty a first question is
 * drawn near. 2 is where the old formula happened to park a user who
 * got everything wrong, which made it the least disruptive choice.
 *
 * It is a starting point and not a floor, which is worth stating
 * because the name suggests otherwise: shrinkage pulls toward the
 * prior only while `w` is small, so sustained wrong answers go
 * *through* it. All-wrong mastery is exactly `10 / (n + 5)` -- 1.667
 * at n=1, 1.0 at n=5, 0.4 at n=20, approaching 0 and never bounded
 * below. The *old* formula was the one with a floor: its exposure term
 * held an all-wrong user at 2.0 from n=20 on and only ever rose. The
 * two cross at n around 4-5.
 *
 * `MASTERY_PRIOR_ATTEMPTS` (K) is the prior's weight expressed as a
 * number of questions: at n = K the estimate is exactly half prior,
 * half measured. 5 was chosen against the alternatives -- K=3 reaches
 * mastery 4.0 off a single correct answer (still too eager), K=8 needs
 * 20 correct answers to pass 7.7 (slower than a user's patience).
 *
 * Raising either one raises how much the platform pays out, because
 * points reward the gap between difficulty and mastery: read POINTS.md
 * before touching them, and expect the donation/subscription arithmetic
 * there to move with them.
 *
 * ## Recomputing stored rows
 *
 * `mastery` is a *pure function of the four sums stored beside it*, so
 * changing this formula does not need replies replayed -- one UPDATE
 * brings every existing row to the new definition:
 *
 *     UPDATE castor.user_concept_stat
 *     SET mastery =
 *             (attempt_count / (attempt_count + 5.0e0)) *
 *                 (0.625e0 * (scoring_total / attempt_count)
 *                  + 0.375e0 * ((weighted_sum + 3.0e0 * (scoring_total / attempt_count))
 *                               / (decay_sum + 3.0e0)))
 *             + (1 - attempt_count / (attempt_count + 5.0e0)) * 2.0e0,
 *         updated_at = CURRENT_TIMESTAMP(3)
 *     WHERE attempt_count > 0;
 *
 * Two things that cost measurement to find out, so they are recorded
 * here rather than rediscovered:
 *
 *  - **Every constant has to be in e-notation.** Written `5` and
 *    `0.625`, MySQL evaluates the expression in DECIMAL, whose division
 *    keeps only four extra digits of scale, and the result disagrees
 *    with this function from about the 9th decimal onward -- measured
 *    at ~7e-9 across a sample of rows, every row different. `5.0e0`
 *    forces IEEE double and makes it agree bit-for-bit. `(1 - w)` has
 *    to stay written out the same way rather than simplified to
 *    `5 / (n + 5)`, for the same reason.
 *  - **`user_stat_history.weighted_mastery` cannot be recomputed** --
 *    it is a daily snapshot, and the per-concept rows that produced it
 *    were not kept. So a formula change leaves a permanent step in the
 *    mastery curve on /analysis at its date. Deliberately out of scope
 *    for the UPDATE above; see ANALYSIS.md ③.
 *
 * The 2026-12-10 change needed no such UPDATE in the end: the
 * production table was still empty (confirmed 2026-12-11), so there was
 * nothing to bring forward. Nothing in this repo runs a recompute
 * automatically and nothing detects a skipped one -- the symptom is a
 * `mastery` that disagrees with its own four sums, which no screen
 * shows -- so a future change has to say out loud that it is needed.
 */

/** Mastery assumed for a concept with no evidence yet, 0-10. */
export const MASTERY_PRIOR = 2;

/**
 * The prior's weight, in answered questions. At this many attempts the
 * estimate is half prior and half measured.
 */
export const MASTERY_PRIOR_ATTEMPTS = 5;

/**
 * Lifetime accuracy's share of measured skill (`recent` takes the
 * rest). The pair is 0.5:0.3 from the pre-2026-12-10 formula,
 * renormalised to sum to 1.
 */
export const ACCURACY_WEIGHT = 0.625;

/** Decayed recent performance's share of measured skill. */
export const RECENT_WEIGHT = 1 - ACCURACY_WEIGHT;

/**
 * Lifetime accuracy's weight as `recent`'s own prior, in decayed
 * attempts:
 *
 *     recent = (weighted_sum + Kr x accuracy) / (decay_sum + Kr)
 *
 * `decay_sum` falls back toward 1 after a gap, which left `recent`
 * equal to the single comeback answer: for a user sitting at mastery
 * 4.40, one question after 60 days away decided between 6.06 and 2.79.
 * With Kr = 3 the same coin flip spans 4.98 to 3.87.
 *
 * The target is lifetime accuracy rather than MASTERY_PRIOR so that
 * thin recent evidence makes the trend term go quiet (recent restates
 * accuracy) instead of guessing at a beginner. It also means
 * `decay_sum + Kr` is never 0.
 */
export const RECENT_PRIOR_ATTEMPTS = 3;

/**
 * E-folding period, in days, for the recent-performance decay: an
 * attempt's weight in `weighted_sum`/`decay_sum` falls by 1/e every
 * seven days.
 *
 * `analysis.ts` deliberately keeps its own `FORGETTING_BASE_DAYS` at
 * the same value instead of importing this one -- they are two
 * different knobs (how fast old answers stop counting, versus how fast
 * a concept is assumed to be forgotten) that currently agree, and one
 * constant would make tuning either of them silently tune the other.
 */
export const RECENT_DECAY_DAYS = 7;

/**
 * How much weight the measured skill carries at `attemptCount`
 * attempts, 0-1. The remainder goes to MASTERY_PRIOR.
 *
 *     n:  1      3      5      10     20     50     100
 *     w:  0.167  0.375  0.500  0.667  0.800  0.909  0.952
 *
 * Deliberately `n / (n + K)` rather than the old log-with-a-ceiling:
 * it never reaches 1, so a long-practised concept's mastery is still
 * (slightly) conservative, the derivative is continuous -- the old
 * form had a hard corner at n = 20 where exposure stopped moving --
 * and K reads directly as a number of questions.
 */
export const evidenceWeight = (attemptCount: number): number =>
  attemptCount / (attemptCount + MASTERY_PRIOR_ATTEMPTS);

/**
 * Mastery, 0-10, from the running sums on `user_concept_stat`.
 *
 * Pure and total: the caller has already folded this answer into the
 * sums, so this does no I/O and has no notion of "first attempt" --
 * a brand-new row is just n = 1. `attemptCount` of 0 returns the bare
 * prior, which is the same thing a missing row means.
 */
export const computeMastery = ({
  accuracy,
  weightedSum,
  decaySum,
  attemptCount,
}: {
  /** `scoring_total / attempt_count`, 0-10. */
  accuracy: number;
  /** `weighted_sum`: scores decayed toward the present. */
  weightedSum: number;
  /** `decay_sum`: the same decay applied to 1 per attempt. */
  decaySum: number;
  /** `attempt_count`, this answer included. */
  attemptCount: number;
}): number => {
  if (attemptCount <= 0) return MASTERY_PRIOR;
  const recent = (weightedSum + RECENT_PRIOR_ATTEMPTS * accuracy) / (decaySum + RECENT_PRIOR_ATTEMPTS);
  const skill = ACCURACY_WEIGHT * accuracy + RECENT_WEIGHT * recent;
  const w = evidenceWeight(attemptCount);
  return w * skill + (1 - w) * MASTERY_PRIOR;
};
