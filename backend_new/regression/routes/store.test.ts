import { eq } from 'drizzle-orm';
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { app } from 'src/app';
import { closeDb, getDb } from 'src/db/client';
import { z } from 'zod';
import {
  charityCategoryTable,
  guardianTable,
  pointTransactionTable,
  userGuardianTable,
  userSubscriptionTable,
  userTable,
} from 'src/db/schema';

vi.mock('src/lib/firebaseAdmin', () => ({ verifyIdTokenUid: vi.fn() }));
import { verifyIdTokenUid } from 'src/lib/firebaseAdmin';
import {
  getStoreSpeciesResponseSchema,
  postStoreRedeemResponseSchema,
} from 'src/routes/store';
import { BETA_SALE_SPECIES_CODES } from 'src/lib/beta';

type GetStoreSpeciesResponse = z.infer<typeof getStoreSpeciesResponseSchema>;
type PostRedeemResponse = z.infer<typeof postStoreRedeemResponseSchema>;
type ErrorBody = { message: string; code?: string };

const getSpecies = () => app.request('/api/store/species');

const postRedeem = (body: unknown) =>
  app.request('/api/store/redeem', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });

const clearTables = async () => {
  const db = getDb();
  await db.delete(pointTransactionTable);
  await db.delete(userGuardianTable);
  // Before the categories: guardian.category_id references them.
  await db.delete(guardianTable);
  await db.delete(charityCategoryTable);
  await db.delete(userSubscriptionTable);
  await db.delete(userTable);
};

const DAY_MS = 24 * 60 * 60 * 1000;

/**
 * A subscription period granting paid access right now. `cancelled` is
 * deliberately still entitled -- the period already paid for runs to its
 * end -- which is the case the VIP gate must not reject.
 */
const seedSubscription = async (userId: number, status = 'active', endsInDays = 30) => {
  const db = getDb();
  const now = new Date();
  await db.insert(userSubscriptionTable).values({
    userId,
    plan: 'monthly',
    status,
    currentPeriodStart: new Date(now.getTime() - DAY_MS),
    currentPeriodEnd: new Date(now.getTime() + endsInDays * DAY_MS),
    provider: 'ecpay',
    providerRef: `fixture-${userId}-${status}`,
    createdAt: now,
    updatedAt: now,
  });
};

const seedCategory = async (code: string) => {
  const [{ insertId }] = await getDb()
    .insert(charityCategoryTable)
    .values({ code, name: `${code} category`, sortOrder: 1, isActive: true, createdAt: new Date() });
  return insertId;
};

const seedUser = async (totalPoints = 0) => {
  const db = getDb();
  const [{ insertId: userId }] = await db.insert(userTable).values({
    firebaseUid: 'fixture-uid',
    email: 'fixture-user@example.com',
    name: 'fixture user',
    totalPoints,
    lifetimePoints: totalPoints,
    createdAt: new Date(),
    updatedAt: new Date(),
  });
  return userId;
};

const seedSpecies = async (overrides: Partial<typeof guardianTable.$inferInsert> = {}) => {
  const db = getDb();
  const [{ insertId: speciesId }] = await db.insert(guardianTable).values({
    code: 'forest',
    name: '森林之蛋',
    cost: 20,
    sortOrder: 0,
    isActive: true,
    createdAt: new Date(),
    updatedAt: new Date(),
    ...overrides,
  });
  return speciesId;
};

describe('store routes', () => {
  beforeAll(clearTables);

  beforeEach(() => {
    vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
  });

  afterEach(clearTables);

  afterAll(async () => {
    await closeDb();
  });

  describe('GET /species', () => {
    it('rejects with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdTokenUid).mockResolvedValue(null);
      const res = await getSpecies();
      expect(res.status).toBe(401);
    });

    it('lists active species ordered by sort_order with owned=false and the current totalPoints', async () => {
      await seedUser(50);
      await seedSpecies({ code: 'ocean', name: '海洋之蛋', cost: 30, sortOrder: 1 });
      await seedSpecies({ code: 'forest', name: '森林之蛋', cost: 20, sortOrder: 0 });

      const res = await getSpecies();
      expect(res.status).toBe(200);
      const body = (await res.json()) as GetStoreSpeciesResponse;
      expect(body.totalPoints).toBe(50);
      expect(body.data.map((s) => s.code)).toEqual(['forest', 'ocean']);
      expect(body.data.every((s) => s.owned === false)).toBe(true);
      // null, not 0: the species has no level at all, which the
      // collection view renders differently from "owned but at LV1".
      expect(body.data.every((s) => s.level === null)).toBe(true);
    });

    it('excludes inactive species from the listing', async () => {
      await seedUser(50);
      await seedSpecies({ code: 'forest', isActive: true });
      await seedSpecies({ code: 'retired', isActive: false });

      const res = await getSpecies();
      const body = (await res.json()) as GetStoreSpeciesResponse;
      expect(body.data.map((s) => s.code)).toEqual(['forest']);
    });

    it('marks a species owned=true once the user has redeemed it', async () => {
      const userId = await seedUser(50);
      const speciesId = await seedSpecies();
      const db = getDb();
      await db.insert(userGuardianTable).values({ userId, guardianId: speciesId, createdAt: new Date(), updatedAt: new Date() });

      const res = await getSpecies();
      const body = (await res.json()) as GetStoreSpeciesResponse;
      expect(body.data[0].owned).toBe(true);
      expect(body.data[0].level).toBe(1);
    });

    // The shelf is where someone chooses what to support, so it has to
    // name the cause. It used to send only `theme`, a column holding a
    // copy of the category's name -- true by coincidence for every row
    // that existed, and false as soon as one category holds two eggs. The
    // column is gone; this is the only name of a cause on the shelf.
    it('names the category a species supports, and sends null for one tied to none', async () => {
      await seedUser(50);
      const categoryId = await seedCategory('forest');
      await seedSpecies({ code: 'deer', sortOrder: 0, categoryId });
      await seedSpecies({ code: 'fennec', sortOrder: 1 });

      const body = (await (await getSpecies()).json()) as GetStoreSpeciesResponse;
      expect(body.data.find((s) => s.code === 'deer')?.category).toEqual({
        id: categoryId,
        name: 'forest category',
      });
      // null, not omitted: the card branches on it to say "any category".
      expect(body.data.find((s) => s.code === 'fennec')?.category).toBeNull();
    });

    // A left join, not an inner one. An inner join would have dropped
    // every egg with no category off the shelf -- which is the VIP egg, so
    // the one species this gate exists for would never have been on sale.
    it('still lists a species that supports no category', async () => {
      await seedUser(50);
      await seedSpecies({ code: 'fennec' });

      const body = (await (await getSpecies()).json()) as GetStoreSpeciesResponse;
      expect(body.data.map((s) => s.code)).toEqual(['fennec']);
    });

    // The card locks on this, and POST /redeem enforces it. Default false
    // rather than absent, so a client never has to treat the two alike.
    it('reports whether a species needs paid access', async () => {
      await seedUser(50);
      await seedSpecies({ code: 'deer', sortOrder: 0 });
      await seedSpecies({ code: 'fennec', sortOrder: 1, requiresSubscription: true });

      const body = (await (await getSpecies()).json()) as GetStoreSpeciesResponse;
      expect(body.data.find((s) => s.code === 'deer')?.requiresSubscription).toBe(false);
      expect(body.data.find((s) => s.code === 'fennec')?.requiresSubscription).toBe(true);
    });

    // Beta shows the whole shelf and sells a few of it, so the card
    // needs to be told which of the two an egg is. Reported per row by
    // the server and not worked out by the client: the webapp's own beta
    // flag is a separate, build-time copy, and a shelf deciding this for
    // itself could offer an egg POST /redeem then refuses.
    it('reports nothing beta-locked outside beta, whatever the code', async () => {
      await seedUser(50);
      await seedSpecies({ code: 'cat', sortOrder: 0 });
      await seedSpecies({ code: 'fennec', sortOrder: 1, requiresSubscription: true });

      const body = (await (await getSpecies()).json()) as GetStoreSpeciesResponse;
      expect(body.data.every((s) => s.betaLocked === false)).toBe(true);
    });

    it('reports only the eggs beta sells as unlocked under BETA_MODE', async () => {
      process.env.BETA_MODE = 'true';
      try {
        await seedUser(50);
        const [onSale] = BETA_SALE_SPECIES_CODES;
        await seedSpecies({ code: onSale, sortOrder: 0 });
        await seedSpecies({ code: 'fennec', sortOrder: 1, requiresSubscription: true });

        const body = (await (await getSpecies()).json()) as GetStoreSpeciesResponse;
        // Still listed, both of them -- the locked egg is shown with its
        // button disabled, not dropped off the shelf.
        expect(body.data).toHaveLength(2);
        expect(body.data.find((s) => s.code === onSale)?.betaLocked).toBe(false);
        expect(body.data.find((s) => s.code === 'fennec')?.betaLocked).toBe(true);
      } finally {
        delete process.env.BETA_MODE;
      }
    });

    // The collection view sorts by progress, so it needs the grown level
    // and not merely the fact of ownership.
    it('reports the grown level of an owned species', async () => {
      const userId = await seedUser(50);
      const speciesId = await seedSpecies();
      await getDb()
        .insert(userGuardianTable)
        .values({ userId, guardianId: speciesId, level: 4, xp: 120, createdAt: new Date(), updatedAt: new Date() });

      const res = await getSpecies();
      const body = (await res.json()) as GetStoreSpeciesResponse;
      expect(body.data[0].level).toBe(4);
    });
  });

  describe('POST /redeem', () => {
    it('rejects with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdTokenUid).mockResolvedValue(null);
      const res = await postRedeem({ speciesId: 1 });
      expect(res.status).toBe(401);
    });

    it('creates a user_guardian row, deducts totalPoints (not lifetimePoints), and logs a SPEND_EGG_REDEEM transaction', async () => {
      const userId = await seedUser(50);
      const speciesId = await seedSpecies({ cost: 20 });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(200);
      const body = (await res.json()) as PostRedeemResponse;
      expect(body.totalPoints).toBe(30);
      expect(body.guardian).toMatchObject({ speciesId, level: 1, xp: 0 });

      const db = getDb();
      const [guardian] = await db.select().from(userGuardianTable).where(eq(userGuardianTable.userId, userId));
      expect(guardian).toMatchObject({ guardianId: speciesId, level: 1, xp: 0 });

      const [updatedUser] = await db.select().from(userTable).where(eq(userTable.id, userId));
      expect(updatedUser.totalPoints).toBe(30);
      expect(updatedUser.lifetimePoints).toBe(50);

      const [transaction] = await db
        .select()
        .from(pointTransactionTable)
        .where(eq(pointTransactionTable.userId, userId));
      expect(transaction).toMatchObject({ type: 'SPEND_EGG_REDEEM', amount: -20, balanceAfter: 30, replyId: null });
    });

    it('rejects with 400 when totalPoints is below the species cost', async () => {
      await seedUser(10);
      const speciesId = await seedSpecies({ cost: 20 });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(400);
      const body = (await res.json()) as ErrorBody;
      expect(body.code).toBe('INSUFFICIENT_POINTS');
    });

    it('rejects with 400 when the user already owns a guardian of that species', async () => {
      const userId = await seedUser(100);
      const speciesId = await seedSpecies({ cost: 20 });
      const db = getDb();
      await db.insert(userGuardianTable).values({ userId, guardianId: speciesId, createdAt: new Date(), updatedAt: new Date() });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(400);
      const body = (await res.json()) as ErrorBody;
      expect(body.code).toBe('ALREADY_OWNED');
    });

    it('rejects with 404 for an unknown speciesId', async () => {
      await seedUser(100);

      const res = await postRedeem({ speciesId: 999999 });
      expect(res.status).toBe(404);
    });

    it('rejects with 404 for an inactive species', async () => {
      await seedUser(100);
      const speciesId = await seedSpecies({ isActive: false });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(404);
    });

    it('rejects a subscriber-only species with SUBSCRIPTION_REQUIRED when the user has no paid access', async () => {
      const userId = await seedUser(100);
      const speciesId = await seedSpecies({ requiresSubscription: true, cost: 10 });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(400);
      expect(((await res.json()) as ErrorBody).code).toBe('SUBSCRIPTION_REQUIRED');

      // The frontend gate is bypassable by design, so this one carries the
      // rule: nothing may be spent and no guardian may exist afterwards.
      const db = getDb();
      const [user] = await db.select().from(userTable).where(eq(userTable.id, userId));
      expect(user.totalPoints).toBe(100);
      expect(await db.select().from(userGuardianTable)).toHaveLength(0);
    });

    it('redeems a subscriber-only species for a subscriber', async () => {
      const userId = await seedUser(100);
      await seedSubscription(userId);
      const speciesId = await seedSpecies({ requiresSubscription: true, cost: 10 });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(200);
      expect(((await res.json()) as PostRedeemResponse).totalPoints).toBe(90);
    });

    it('redeems a subscriber-only species for a cancelled subscription still inside its paid period', async () => {
      const userId = await seedUser(100);
      await seedSubscription(userId, 'cancelled');
      const speciesId = await seedSpecies({ requiresSubscription: true, cost: 10 });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(200);
    });

    it('rejects a subscriber-only species once its paid period has ended', async () => {
      const userId = await seedUser(100);
      await seedSubscription(userId, 'active', -1);
      const speciesId = await seedSpecies({ requiresSubscription: true, cost: 10 });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(400);
      expect(((await res.json()) as ErrorBody).code).toBe('SUBSCRIPTION_REQUIRED');
    });

    // The subscriber-only egg is the one paid feature BETA_MODE leaves
    // closed, so this is a deliberate asymmetry with the analysis gate
    // and the growth bonus, both of which beta opens. /box shows the egg
    // with its button disabled, and this is what stops points plus a
    // crafted POST being enough -- the egg's category_id is NULL, which
    // is what lets its owner direct a real donation anywhere.
    //
    // It also pins the order of the two refusals. Beta does not sell
    // this egg either, so BETA_LOCKED would be true as well;
    // SUBSCRIPTION_REQUIRED is the rule that outlives beta, so it is
    // the one reported.
    it('still refuses a subscriber-only species under BETA_MODE', async () => {
      process.env.BETA_MODE = 'true';
      try {
        await seedUser(100);
        const speciesId = await seedSpecies({ requiresSubscription: true, cost: 10 });

        const res = await postRedeem({ speciesId });
        expect(res.status).toBe(400);
        expect(((await res.json()) as ErrorBody).code).toBe('SUBSCRIPTION_REQUIRED');
      } finally {
        delete process.env.BETA_MODE;
      }
    });

    // The other half of the beta shelf. The frontend disables the button
    // and labels it, which is a product decision; this is what makes it
    // one -- a redeemed egg ends at LV5 in a real donation to its
    // category, and the categories beta leaves closed are the ones whose
    // organisation list is not ready, so points plus a crafted POST must
    // not reach them.
    it('refuses an egg beta does not sell, and spends nothing', async () => {
      process.env.BETA_MODE = 'true';
      try {
        const userId = await seedUser(100);
        const speciesId = await seedSpecies({ code: 'not-on-sale-in-beta', cost: 10 });

        const res = await postRedeem({ speciesId });
        expect(res.status).toBe(400);
        expect(((await res.json()) as ErrorBody).code).toBe('BETA_LOCKED');

        const db = getDb();
        const [user] = await db.select().from(userTable).where(eq(userTable.id, userId));
        expect(user.totalPoints).toBe(100);
        expect(await db.select().from(userGuardianTable)).toHaveLength(0);
      } finally {
        delete process.env.BETA_MODE;
      }
    });

    it('redeems an egg beta does sell', async () => {
      process.env.BETA_MODE = 'true';
      try {
        await seedUser(100);
        const [onSale] = BETA_SALE_SPECIES_CODES;
        const speciesId = await seedSpecies({ code: onSale, cost: 10 });

        const res = await postRedeem({ speciesId });
        expect(res.status).toBe(200);
        expect(((await res.json()) as PostRedeemResponse).totalPoints).toBe(90);
      } finally {
        delete process.env.BETA_MODE;
      }
    });

    // Beta is the only thing that list gates. Off, it must gate nothing:
    // a code nobody thought to add to it is on sale like any other.
    it('redeems an egg outside the beta list once beta is off', async () => {
      await seedUser(100);
      const speciesId = await seedSpecies({ code: 'not-on-sale-in-beta', cost: 10 });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(200);
    });

    it('reports ALREADY_OWNED rather than SUBSCRIPTION_REQUIRED when a lapsed subscriber owns a subscriber-only egg', async () => {
      const userId = await seedUser(100);
      const speciesId = await seedSpecies({ requiresSubscription: true, cost: 10 });
      const db = getDb();
      await db.insert(userGuardianTable).values({
        userId,
        guardianId: speciesId,
        createdAt: new Date(),
        updatedAt: new Date(),
      });

      const res = await postRedeem({ speciesId });
      expect(res.status).toBe(400);
      expect(((await res.json()) as ErrorBody).code).toBe('ALREADY_OWNED');
    });

    it('does not deduct points or create a guardian row when redemption fails', async () => {
      const userId = await seedUser(10);
      const speciesId = await seedSpecies({ cost: 20 });

      await postRedeem({ speciesId });

      const db = getDb();
      const [updatedUser] = await db.select().from(userTable).where(eq(userTable.id, userId));
      expect(updatedUser.totalPoints).toBe(10);
      const guardians = await db.select().from(userGuardianTable).where(eq(userGuardianTable.userId, userId));
      expect(guardians).toHaveLength(0);
    });
  });

  /**
   * What the OpenAPI document promises, against what is sent.
   *
   * The key checks are separate from the parse because zod strips
   * unknown keys instead of rejecting them, and the handler's
   * `satisfies` does not catch an extra one either: a row with
   * properties the schema does not mention is still assignable to it.
   */
  it('sends exactly what the OpenAPI document describes', async () => {
    await seedUser(100);
    const speciesId = await seedSpecies({ cost: 20 });

    const shelf: unknown = await (await getSpecies()).json();
    const shelfParsed = getStoreSpeciesResponseSchema.safeParse(shelf);
    expect(shelfParsed.error?.issues ?? []).toEqual([]);
    expect(Object.keys(shelf as object).sort()).toEqual(['data', 'totalPoints']);
    expect(Object.keys((shelf as { data: object[] }).data[0]).sort()).toEqual([
      'betaLocked',
      'category',
      'code',
      'cost',
      'id',
      'level',
      'name',
      'owned',
      'requiresSubscription',
    ]);

    const redeemed: unknown = await (await postRedeem({ speciesId })).json();
    expect(postStoreRedeemResponseSchema.safeParse(redeemed).error?.issues ?? []).toEqual([]);
    expect(Object.keys(redeemed as object).sort()).toEqual(['guardian', 'totalPoints']);
    expect(Object.keys((redeemed as { guardian: object }).guardian).sort()).toEqual([
      'id',
      'level',
      'speciesId',
      'xp',
    ]);
  });
});
