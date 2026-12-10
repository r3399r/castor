import { describe, expect, it } from 'vitest';
import {
  computeMastery,
  evidenceWeight,
  MASTERY_PRIOR,
  MASTERY_PRIOR_ATTEMPTS,
  ACCURACY_WEIGHT,
  RECENT_WEIGHT,
} from 'src/lib/mastery';

/**
 * The mastery formula.
 *
 * Worth a unit test rather than only the reply regression tests: this
 * number decides which questions adaptive selection serves *and* how
 * many points an answer is worth, and the two properties that matter
 * most about it -- that it starts at the prior and that wrong answers
 * move it down -- are exactly what the pre-2026-12-10 formula got wrong
 * while every route test still passed.
 *
 * The worked numbers here are the same ones in the SELECTION.md table,
 * on purpose: that document is what gets read when the sampling looks
 * wrong, so its arithmetic should fail here if it drifts.
 */
describe('computeMastery', () => {
  const afterPerfect = (n: number) =>
    computeMastery({ accuracy: 10, recentPerformance: 10, attemptCount: n });
  const afterFailed = (n: number) =>
    computeMastery({ accuracy: 0, recentPerformance: 0, attemptCount: n });

  it('returns the bare prior with no evidence', () => {
    expect(computeMastery({ accuracy: 0, recentPerformance: 0, attemptCount: 0 })).toBe(MASTERY_PRIOR);
    // Negative is not reachable from the table (attempt_count is
    // UNSIGNED), but the function is total rather than trusting that.
    expect(computeMastery({ accuracy: 10, recentPerformance: 10, attemptCount: -1 })).toBe(MASTERY_PRIOR);
  });

  it('does not treat one correct answer as near-mastery', () => {
    // The headline fix. The old formula returned 8.455 here, off a
    // single question, and adaptive selection then bracketed the next
    // question around 8.455.
    expect(afterPerfect(1)).toBeCloseTo(3.333, 3);
    expect(afterPerfect(3)).toBeCloseTo(5, 3);
    expect(afterPerfect(10)).toBeCloseTo(7.333, 3);
    expect(afterPerfect(20)).toBeCloseTo(8.4, 3);
  });

  it('moves mastery down, not up, as wrong answers accumulate', () => {
    // The old exposure term only ever grew, so 20 wrong answers *raised*
    // mastery to 2.0 -- the user got credit for being persistently bad.
    expect(afterFailed(1)).toBeCloseTo(1.667, 3);
    expect(afterFailed(10)).toBeCloseTo(0.667, 3);
    expect(afterFailed(50)).toBeCloseTo(0.182, 3);
    expect(afterFailed(10)).toBeLessThan(afterFailed(1));
    expect(afterFailed(50)).toBeLessThan(afterFailed(10));

    // MASTERY_PRIOR is a starting point, not a floor -- the name invites
    // the opposite reading, so pin it. Every value above is below the
    // prior, and the old formula could not produce that: its exposure
    // term held an all-wrong user at exactly 2.0 from n=20 onward. The
    // all-wrong curve is 10/(n+5), bounded below only by 0.
    for (const n of [1, 5, 10, 20, 50]) expect(afterFailed(n)).toBeLessThan(MASTERY_PRIOR);
  });

  it('converges toward measured skill without ever quite reaching it', () => {
    // Asymptotic by construction: w = n/(n+K) < 1 for all finite n, so a
    // long-practised concept stays slightly conservative. A formula that
    // saturated (the old one did, at n = 20) reports certainty it has
    // not earned, and pins mastery at exactly 10 for a perfect record.
    expect(afterPerfect(1000)).toBeLessThan(10);
    expect(afterPerfect(1000)).toBeCloseTo(9.96, 2);
    expect(afterPerfect(100)).toBeGreaterThan(afterPerfect(20));
  });

  it('stays inside 0-10, the scale question.difficulty lives on', () => {
    for (const n of [1, 5, 20, 100]) {
      expect(afterPerfect(n)).toBeLessThanOrEqual(10);
      expect(afterFailed(n)).toBeGreaterThanOrEqual(0);
    }
  });

  it('keeps the 5:3 accuracy-to-recent ratio of the formula it replaced', () => {
    // Renormalised, not reweighted: this change moves only the
    // evidence-vs-prior split. 0.625/0.375 == 0.5/0.3.
    expect(ACCURACY_WEIGHT / RECENT_WEIGHT).toBeCloseTo(0.5 / 0.3, 10);
    expect(ACCURACY_WEIGHT + RECENT_WEIGHT).toBe(1);
    // Which means the two inputs reach the full scale between them: a
    // perfect record at high n must be able to approach 10, and the
    // pre-renormalisation pair (summing to 0.8) could not.
    expect(
      computeMastery({ accuracy: 10, recentPerformance: 10, attemptCount: 1e6 })
    ).toBeCloseTo(10, 4);
  });

  it('weights recent performance apart from lifetime accuracy', () => {
    // Someone who has improved: same attempts, same prior, but the
    // decayed recent figure is higher than the lifetime one.
    const improving = computeMastery({ accuracy: 4, recentPerformance: 9, attemptCount: 20 });
    const declining = computeMastery({ accuracy: 9, recentPerformance: 4, attemptCount: 20 });
    expect(improving).toBeGreaterThan(computeMastery({ accuracy: 4, recentPerformance: 4, attemptCount: 20 }));
    // Accuracy still carries the larger share, so a strong lifetime
    // record outranks a strong recent one.
    expect(declining).toBeGreaterThan(improving);
  });
});

describe('evidenceWeight', () => {
  it('is half at K attempts, by definition of K', () => {
    expect(evidenceWeight(MASTERY_PRIOR_ATTEMPTS)).toBe(0.5);
  });

  it('matches the table in src/lib/mastery.ts', () => {
    expect(evidenceWeight(1)).toBeCloseTo(0.167, 3);
    expect(evidenceWeight(3)).toBeCloseTo(0.375, 3);
    expect(evidenceWeight(10)).toBeCloseTo(0.667, 3);
    expect(evidenceWeight(20)).toBeCloseTo(0.8, 3);
    expect(evidenceWeight(50)).toBeCloseTo(0.909, 3);
    expect(evidenceWeight(100)).toBeCloseTo(0.952, 3);
  });

  it('is monotonic and never saturates', () => {
    let previous = evidenceWeight(0);
    expect(previous).toBe(0);
    for (const n of [1, 2, 5, 20, 100, 10_000]) {
      const w = evidenceWeight(n);
      expect(w).toBeGreaterThan(previous);
      expect(w).toBeLessThan(1);
      previous = w;
    }
  });
});
