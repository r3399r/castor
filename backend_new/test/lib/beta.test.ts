import { afterEach, describe, expect, it } from 'vitest';
import {
  BETA_SALE_SPECIES_CODES,
  hasPracticeAccess,
  isBetaLocked,
  isBetaMode,
} from 'src/lib/beta';

/**
 * The flag's failure direction is what matters here, not the happy path:
 * a misspelled or missing value must leave the paywall standing. The
 * alternative -- truthy-string parsing -- would open every paid feature
 * for `BETA_MODE=false`.
 */
describe('isBetaMode', () => {
  const original = process.env.BETA_MODE;

  afterEach(() => {
    if (original === undefined) delete process.env.BETA_MODE;
    else process.env.BETA_MODE = original;
  });

  it('is on for exactly "true"', () => {
    process.env.BETA_MODE = 'true';
    expect(isBetaMode()).toBe(true);
  });

  it('is off when unset', () => {
    delete process.env.BETA_MODE;
    expect(isBetaMode()).toBe(false);
  });

  it.each(['false', 'False', 'TRUE', '1', 'yes', ''])('is off for %o', (value) => {
    process.env.BETA_MODE = value;
    expect(isBetaMode()).toBe(false);
  });
});

/**
 * The shelf shows every egg under beta and sells a few; this is the
 * "few". Its failure direction is the opposite of isBetaMode's and just
 * as deliberate: an unknown code -- renamed, mistyped, or a species
 * added after this list was written -- is locked, so the mistake costs a
 * sale rather than opening a category whose organisation list is not
 * ready.
 */
describe('isBetaLocked', () => {
  const original = process.env.BETA_MODE;

  afterEach(() => {
    if (original === undefined) delete process.env.BETA_MODE;
    else process.env.BETA_MODE = original;
  });

  it('locks nothing at all outside beta', () => {
    delete process.env.BETA_MODE;
    expect(isBetaLocked('fennec')).toBe(false);
    expect(isBetaLocked('nonesuch')).toBe(false);
    for (const code of BETA_SALE_SPECIES_CODES) expect(isBetaLocked(code)).toBe(false);
  });

  it('leaves the eggs beta sells unlocked', () => {
    process.env.BETA_MODE = 'true';
    for (const code of BETA_SALE_SPECIES_CODES) expect(isBetaLocked(code)).toBe(false);
  });

  // The seeded eight, minus whatever beta currently sells, so changing
  // the list changes which codes this expects rather than failing.
  it('locks every other seeded egg under beta, including the subscriber-only one', () => {
    process.env.BETA_MODE = 'true';
    const seeded = ['cat', 'otter', 'dog', 'rabbit', 'penguin', 'bird', 'deer', 'fennec'];
    const closed = seeded.filter((code) => !BETA_SALE_SPECIES_CODES.includes(code));
    expect(closed).toContain('fennec');
    for (const code of closed) expect(isBetaLocked(code)).toBe(true);
  });

  it('locks a code it has never heard of under beta', () => {
    process.env.BETA_MODE = 'true';
    expect(isBetaLocked('')).toBe(true);
    expect(isBetaLocked('Cat')).toBe(true);
    expect(isBetaLocked('a-species-added-next-week')).toBe(true);
  });

  it('sells at least one egg, and not the subscriber-only one', () => {
    expect(BETA_SALE_SPECIES_CODES.length).toBeGreaterThan(0);
    expect(BETA_SALE_SPECIES_CODES).not.toContain('fennec');
  });
});

/**
 * The closed-beta practice whitelist, and the direction that matters is
 * the one the other two flags do not share: this must fail **open**.
 *
 * `user.beta` alone, or `isBetaMode() ? user.beta : user.beta`, would
 * lock every existing account out of practice the moment BETA_MODE came
 * off -- a product-wide outage caused by turning a flag off, which is
 * the one deploy nobody expects to break anything. The tests below pin
 * both halves so that phrasing cannot come back.
 */
describe('hasPracticeAccess', () => {
  const original = process.env.BETA_MODE;

  afterEach(() => {
    if (original === undefined) delete process.env.BETA_MODE;
    else process.env.BETA_MODE = original;
  });

  it('lets everyone practise outside beta, on or off the list', () => {
    delete process.env.BETA_MODE;
    expect(hasPracticeAccess({ beta: false })).toBe(true);
    expect(hasPracticeAccess({ beta: true })).toBe(true);
  });

  // The failure direction: a typo in BETA_MODE must not close practice.
  it.each(['false', 'False', 'TRUE', '1', 'yes', ''])(
    'lets a user off the list practise when BETA_MODE is %o',
    (value) => {
      process.env.BETA_MODE = value;
      expect(hasPracticeAccess({ beta: false })).toBe(true);
    }
  );

  it('admits only the list under beta', () => {
    process.env.BETA_MODE = 'true';
    expect(hasPracticeAccess({ beta: true })).toBe(true);
    expect(hasPracticeAccess({ beta: false })).toBe(false);
  });

  // Beta is the opposite way round for the two things it gates: it opens
  // the paid features to everyone and closes practice to all but the
  // list. A refactor that unified them would break exactly this.
  it('is independent of the paid-feature side of beta', () => {
    process.env.BETA_MODE = 'true';
    expect(isBetaMode()).toBe(true);
    expect(hasPracticeAccess({ beta: false })).toBe(false);
  });
});
