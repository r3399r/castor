import {
  afterAll,
  afterEach,
  beforeAll,
  beforeEach,
  describe,
  expect,
  it,
  vi,
} from 'vitest';
import { eq } from 'drizzle-orm';
import type { z } from 'zod';
import { app } from 'src/app';
import { closeDb, getDb } from 'src/db/client';
import {
  categoryTable,
  charityCategoryTable,
  conceptGroupTable,
  conceptTable,
  guardianTable,
  pointTransactionTable,
  subjectCategoryTable,
  subjectTable,
  userConceptStatTable,
  userGuardianTable,
  userStatHistoryTable,
  userSubscriptionTable,
  userTable,
} from 'src/db/schema';
import { DEFAULT_GRANT_DAYS, GRANT_PLAN_CODE } from 'src/lib/subscription';
import { ADMIN_EMAILS } from 'src/middleware/adminAuth';
import {
  getUserAnalysisResponseSchema,
  getUserGuardianResponseSchema,
  postUserSyncResponseSchema,
  userSchema,
} from 'src/routes/user';

// The admin gate is exercised end-to-end in its own describe block below;
// every other test just needs reads to succeed, so default the mocked
// Firebase verification to the admin identity. verifyIdTokenFull backs
// POST /sync's own (non-admin) identity check; verifyIdTokenUid backs
// /stats and /history's requireUser gate.
vi.mock('src/lib/firebaseAdmin', () => ({
  verifyIdToken: vi.fn(),
  verifyIdTokenFull: vi.fn(),
  verifyIdTokenUid: vi.fn(),
}));
import { verifyIdToken, verifyIdTokenFull, verifyIdTokenUid } from 'src/lib/firebaseAdmin';

type UserDto = {
  id: number;
  firebaseUid: string;
  email: string | null;
  name: string | null;
  avatar: string | null;
  lastLoginAt: string | null;
};

const clearTable = async () => {
  const db = getDb();
  await db.delete(pointTransactionTable);
  // Before both guardian and user: user_guardian holds a foreign key to
  // each. guardian then has to go before charity_category, which it
  // points at in turn.
  await db.delete(userGuardianTable);
  await db.delete(userSubscriptionTable);
  await db.delete(userConceptStatTable);
  await db.delete(userStatHistoryTable);
  await db.delete(conceptTable);
  await db.delete(conceptGroupTable);
  await db.delete(subjectCategoryTable);
  await db.delete(subjectTable);
  await db.delete(categoryTable);
  await db.delete(userTable);
  await db.delete(guardianTable);
  await db.delete(charityCategoryTable);
};

// /stats and /history resolve the caller via requireUser (firebase_uid ->
// user row), separate from both the admin allowlist and /sync's own
// identity check -- this seeds that row.
const seedUser = async () => {
  const db = getDb();
  const [{ insertId: userId }] = await db.insert(userTable).values({
    firebaseUid: 'fixture-uid',
    email: 'fixture-user@example.com',
    name: 'fixture user',
    createdAt: new Date(),
    updatedAt: new Date(),
  });
  return userId;
};

describe('user routes', () => {
  beforeAll(clearTable);

  beforeEach(() => {
    vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
  });

  afterEach(clearTable);

  afterAll(async () => {
    await closeDb();
  });

  it('lists users, empty when there is no data', async () => {
    const res = await app.request('/api/user');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({
      data: [],
      paginate: { total: 0, page: 1, limit: 20, totalPages: 1 },
    });
  });

  it('lists a seeded user with all its columns', async () => {
    await getDb().insert(userTable).values({
      firebaseUid: 'uid-1',
      email: 'a@example.com',
      name: 'Alice',
      avatar: 'https://example.com/a.png',
      lastLoginAt: new Date('2026-01-01T00:00:00Z'),
      createdAt: new Date(),
      updatedAt: new Date(),
    });

    const res = await app.request('/api/user');
    const body = (await res.json()) as { data: UserDto[] };
    expect(body.data).toHaveLength(1);
    expect(body.data[0]).toMatchObject({
      firebaseUid: 'uid-1',
      email: 'a@example.com',
      name: 'Alice',
      avatar: 'https://example.com/a.png',
    });
  });

  it('fetches a user by id', async () => {
    const [{ insertId }] = await getDb()
      .insert(userTable)
      .values({ firebaseUid: 'uid-2', email: 'b@example.com', name: 'Bob' });

    const res = await app.request(`/api/user/${insertId}`);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ email: 'b@example.com', name: 'Bob' });
  });

  it('404s for an unknown user id', async () => {
    const res = await app.request('/api/user/999999');
    expect(res.status).toBe(404);
    expect(await res.json()).toMatchObject({
      status: 404,
      name: 'NotFoundError',
      code: 'NOT_FOUND',
    });
  });

  describe('pagination and sorting', () => {
    it('paginates with limit/offset and reports page metadata', async () => {
      await getDb()
        .insert(userTable)
        .values([
          { firebaseUid: 'uid-c', name: 'c-charlie' },
          { firebaseUid: 'uid-a', name: 'a-alpha' },
          { firebaseUid: 'uid-b', name: 'b-bravo' },
        ]);

      const res = await app.request('/api/user?limit=2&offset=0');
      const body = (await res.json()) as {
        data: UserDto[];
        paginate: { total: number; page: number; limit: number; totalPages: number };
      };
      expect(body.data).toHaveLength(2);
      expect(body.paginate).toEqual({
        total: 3,
        page: 1,
        limit: 2,
        totalPages: 2,
      });

      const page2 = await app.request('/api/user?limit=2&offset=2');
      const page2Body = (await page2.json()) as { data: UserDto[] };
      expect(page2Body.data).toHaveLength(1);
    });

    it('sorts by name ascending and descending', async () => {
      await getDb()
        .insert(userTable)
        .values([
          { firebaseUid: 'uid-c', name: 'c-charlie' },
          { firebaseUid: 'uid-a', name: 'a-alpha' },
          { firebaseUid: 'uid-b', name: 'b-bravo' },
        ]);

      const ascRes = await app.request('/api/user?sort=name&order=asc');
      const ascBody = (await ascRes.json()) as { data: UserDto[] };
      expect(ascBody.data.map((u) => u.name)).toEqual([
        'a-alpha',
        'b-bravo',
        'c-charlie',
      ]);

      const descRes = await app.request('/api/user?sort=name&order=desc');
      const descBody = (await descRes.json()) as { data: UserDto[] };
      expect(descBody.data.map((u) => u.name)).toEqual([
        'c-charlie',
        'b-bravo',
        'a-alpha',
      ]);
    });

    it('rejects an out-of-range limit with 400', async () => {
      const res = await app.request('/api/user?limit=99999');
      expect(res.status).toBe(400);
    });

    it('rejects an invalid sort column with 400', async () => {
      const res = await app.request('/api/user?sort=bogus');
      expect(res.status).toBe(400);
    });
  });

  describe('POST /sync', () => {
    const postSync = () => app.request('/api/user/sync', { method: 'POST' });

    it('rejects with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdTokenFull).mockResolvedValue(null);
      const res = await postSync();
      expect(res.status).toBe(401);
    });

    it('creates a new user row on first sign-in', async () => {
      vi.mocked(verifyIdTokenFull).mockResolvedValue({
        uid: 'new-uid',
        email: 'new@example.com',
        name: 'New User',
        picture: 'https://example.com/new.png',
      });

      const res = await postSync();
      expect(res.status).toBe(201);
      // Sync is the one user-shaped response that also carries the
      // subscription, so it is typed separately from UserDto.
      const body = (await res.json()) as UserDto & {
        subscription: { active: boolean; plan: string | null; expiresAt: string | null };
      };
      expect(body).toMatchObject({
        firebaseUid: 'new-uid',
        email: 'new@example.com',
        name: 'New User',
        avatar: 'https://example.com/new.png',
      });
      expect(body.lastLoginAt).toEqual(expect.any(String));
      // Present even on the create path, so the client never has to
      // branch on the status code to find the field.
      expect(body.subscription).toEqual({ active: false, plan: null, expiresAt: null, entitled: false });

      const rows = await getDb().select().from(userTable).where(eq(userTable.firebaseUid, 'new-uid'));
      expect(rows).toHaveLength(1);
    });

    // Folded into sync so sign-in costs one authenticated request rather
    // than a sync followed by GET /subscription/me.
    it('reports an active subscription alongside the user row', async () => {
      const db = getDb();
      const [{ insertId: userId }] = await db.insert(userTable).values({
        firebaseUid: 'subscriber-uid',
        email: 'subscriber@example.com',
        createdAt: new Date(),
      });
      await db.insert(userSubscriptionTable).values({
        userId,
        plan: 'annual',
        status: 'active',
        currentPeriodStart: new Date(Date.now() - 86_400_000),
        currentPeriodEnd: new Date(Date.now() + 30 * 86_400_000),
        createdAt: new Date(),
      });
      vi.mocked(verifyIdTokenFull).mockResolvedValue({
        uid: 'subscriber-uid',
        email: 'subscriber@example.com',
        name: null,
        picture: null,
      });

      const res = await postSync();
      expect(res.status).toBe(200);
      const body = (await res.json()) as {
        id: number;
        subscription: { active: boolean; plan: string | null; expiresAt: string | null };
      };
      expect(body.id).toBe(userId);
      expect(body.subscription.active).toBe(true);
      expect(body.subscription.plan).toBe('annual');
      expect(new Date(body.subscription.expiresAt!).getTime()).toBeGreaterThan(Date.now());
    });

    it('reports inactive for a returning user whose period has elapsed', async () => {
      const db = getDb();
      const [{ insertId: userId }] = await db.insert(userTable).values({
        firebaseUid: 'lapsed-uid',
        email: 'lapsed@example.com',
        createdAt: new Date(),
      });
      await db.insert(userSubscriptionTable).values({
        userId,
        plan: 'monthly',
        status: 'active',
        currentPeriodStart: new Date(Date.now() - 60 * 86_400_000),
        currentPeriodEnd: new Date(Date.now() - 86_400_000),
        createdAt: new Date(),
      });
      vi.mocked(verifyIdTokenFull).mockResolvedValue({
        uid: 'lapsed-uid',
        email: 'lapsed@example.com',
        name: null,
        picture: null,
      });

      const res = await postSync();
      const body = (await res.json()) as { subscription: { active: boolean } };
      expect(body.subscription.active).toBe(false);
    });

    it('succeeds for a non-admin identity -- /sync is not gated by the admin allowlist', async () => {
      vi.mocked(verifyIdTokenFull).mockResolvedValue({
        uid: 'ordinary-uid',
        email: 'ordinary@example.com',
        name: 'Ordinary User',
        picture: null,
      });

      const res = await postSync();
      expect(res.status).toBe(201);
    });

    it('refreshes lastLoginAt and the avatar for a returning user, leaving name and email untouched', async () => {
      const [{ insertId }] = await getDb().insert(userTable).values({
        firebaseUid: 'returning-uid',
        email: 'original@example.com',
        name: 'Original Name',
        avatar: 'https://example.com/original.png',
        lastLoginAt: new Date('2020-01-01T00:00:00Z'),
        createdAt: new Date('2020-01-01T00:00:00Z'),
        updatedAt: new Date('2020-01-01T00:00:00Z'),
      });
      // Firebase-side profile changed since the row was created. The
      // avatar follows it; the name does not, because the name is
      // self-editable through PUT /me and syncing it back would undo the
      // user's own edit on their next sign-in.
      vi.mocked(verifyIdTokenFull).mockResolvedValue({
        uid: 'returning-uid',
        email: 'changed@example.com',
        name: 'Changed Name',
        picture: 'https://example.com/changed.png',
      });

      const res = await postSync();
      expect(res.status).toBe(200);
      const body = (await res.json()) as UserDto;
      expect(body).toMatchObject({
        id: insertId,
        email: 'original@example.com',
        name: 'Original Name',
        avatar: 'https://example.com/changed.png',
      });
      expect(new Date(body.lastLoginAt!).getTime()).toBeGreaterThan(new Date('2020-01-01T00:00:00Z').getTime());

      const rows = await getDb().select().from(userTable).where(eq(userTable.firebaseUid, 'returning-uid'));
      expect(rows).toHaveLength(1);
      expect(rows[0]!.avatar).toBe('https://example.com/changed.png');
    });

    // Sign-in is Google-only, so a token with no `picture` claim means the
    // user removed their photo -- not that the provider withheld it. The
    // null is therefore written rather than skipped, or an avatar the user
    // deleted would stay on their profile page forever.
    it('clears a returning user avatar when the identity carries no picture', async () => {
      await getDb().insert(userTable).values({
        firebaseUid: 'depictured-uid',
        email: 'depictured@example.com',
        avatar: 'https://example.com/removed.png',
        createdAt: new Date('2020-01-01T00:00:00Z'),
      });
      vi.mocked(verifyIdTokenFull).mockResolvedValue({
        uid: 'depictured-uid',
        email: 'depictured@example.com',
        name: null,
        picture: null,
      });

      const res = await postSync();
      expect(res.status).toBe(200);
      expect((await res.json()).avatar).toBeNull();

      const rows = await getDb().select().from(userTable).where(eq(userTable.firebaseUid, 'depictured-uid'));
      expect(rows[0]!.avatar).toBeNull();
    });

    /**
     * What the OpenAPI document promises, against what is sent.
     *
     * The key check is separate because zod strips unknown keys instead
     * of rejecting them: a column added to the user table and spread
     * into the response would pass the parse while appearing in no
     * document. That spread is gone -- the DTO lists its fields -- and
     * this is what keeps it gone.
     */
    it('sends exactly what the OpenAPI document describes', async () => {
      vi.mocked(verifyIdTokenFull).mockResolvedValue({
        uid: 'contract-uid',
        email: 'contract@example.com',
        name: 'Contract',
        picture: null,
      });

      const res = await postSync();
      expect(res.status).toBe(201);
      const body: unknown = await res.json();

      const parsed = postUserSyncResponseSchema.safeParse(body);
      expect(parsed.error?.issues ?? []).toEqual([]);
      expect(parsed.success).toBe(true);
      expect(Object.keys(body as object).sort()).toEqual([
        'avatar',
        'createdAt',
        'email',
        'firebaseUid',
        'id',
        'lastLoginAt',
        'lifetimePoints',
        'name',
        'subscription',
        'totalPoints',
        'updatedAt',
      ]);
      expect(Object.keys((body as { subscription: object }).subscription).sort()).toEqual([
        'active',
        'entitled',
        'expiresAt',
        'plan',
      ]);
    });
  });

  describe('GET /stats', () => {
    it('rejects with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdTokenUid).mockResolvedValue(null);
      const res = await app.request('/api/user/stats');
      expect(res.status).toBe(401);
    });

    it('returns an empty array when the user has no concept stats', async () => {
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const res = await app.request('/api/user/stats');
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual([]);
    });

    it('computes weighted mastery per concept group and includes untouched groups at mastery 0', async () => {
      const userId = await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const db = getDb();

      const [{ insertId: categoryId }] = await db.insert(categoryTable).values({ name: 'fixture category', createdAt: new Date() });
      const [{ insertId: subjectId }] = await db.insert(subjectTable).values({ name: 'fixture subject', createdAt: new Date() });
      await db.insert(subjectCategoryTable).values({ subjectId, categoryId });
      const [{ insertId: groupA }] = await db.insert(conceptGroupTable).values({ name: 'group a', subjectId, createdAt: new Date() });
      const [{ insertId: groupB }] = await db.insert(conceptGroupTable).values({ name: 'group b', subjectId, createdAt: new Date() });
      const [{ insertId: concept1 }] = await db.insert(conceptTable).values({ name: 'c1', conceptGroupId: groupA, numberOfQuestions: 3, createdAt: new Date() });
      const [{ insertId: concept2 }] = await db.insert(conceptTable).values({ name: 'c2', conceptGroupId: groupA, numberOfQuestions: 1, createdAt: new Date() });
      await db.insert(conceptTable).values({ name: 'c3', conceptGroupId: groupB, numberOfQuestions: 2, createdAt: new Date() });
      await db.insert(userConceptStatTable).values([
        { userId, conceptId: concept1, mastery: 6, createdAt: new Date(), updatedAt: new Date() },
        { userId, conceptId: concept2, mastery: 2, createdAt: new Date(), updatedAt: new Date() },
      ]);

      const res = await app.request('/api/user/stats');
      expect(res.status).toBe(200);
      const body = (await res.json()) as {
        id: number;
        name: string;
        category: { id: number; name: string }[];
        conceptGroup: { id: number; name: string; mastery: number; numberOfQuestions: number }[];
      }[];
      expect(body).toHaveLength(1);
      expect(body[0]).toMatchObject({ id: subjectId, name: 'fixture subject' });
      expect(body[0].category).toEqual([{ id: categoryId, name: 'fixture category' }]);
      const cgA = body[0].conceptGroup.find((g) => g.id === groupA)!;
      const cgB = body[0].conceptGroup.find((g) => g.id === groupB)!;
      // (6*3 + 2*1) / (3+1) = 5
      expect(cgA).toMatchObject({ name: 'group a', mastery: 5, numberOfQuestions: 4 });
      expect(cgB).toMatchObject({ name: 'group b', mastery: 0, numberOfQuestions: 2 });
    });
  });

  describe('GET /history', () => {
    const dateNDaysAgo = (n: number) => new Date(Date.now() - n * 24 * 60 * 60 * 1000).toISOString().slice(0, 10);

    it('rejects with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdTokenUid).mockResolvedValue(null);
      const res = await app.request('/api/user/history');
      expect(res.status).toBe(401);
    });

    it('returns zero-value defaults when the user has no history rows', async () => {
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const res = await app.request('/api/user/history');
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({
        totalAttempts: 0,
        overallAccuracy: 0,
        streakDays: 0,
        activityMap: [],
      });
    });

    it('aggregates attempts/accuracy, computes a 2-day streak, and reports per-day activity', async () => {
      const userId = await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const db = getDb();
      const [{ insertId: subjectId }] = await db.insert(subjectTable).values({ name: 'fixture subject', createdAt: new Date() });
      const [{ insertId: groupId }] = await db.insert(conceptGroupTable).values({ name: 'group', subjectId, createdAt: new Date() });
      await db.insert(conceptTable).values({ name: 'concept', conceptGroupId: groupId, numberOfQuestions: 5, createdAt: new Date() });

      const yesterday = dateNDaysAgo(1);
      const today = dateNDaysAgo(0);
      await db.insert(userStatHistoryTable).values([
        { userId, subjectId, date: yesterday, weightedMastery: 4, dailyAttempts: 2, dailyCorrect: 10, createdAt: new Date(), updatedAt: new Date() },
        { userId, subjectId, date: today, weightedMastery: 6, dailyAttempts: 3, dailyCorrect: 20, createdAt: new Date(), updatedAt: new Date() },
      ]);

      const res = await app.request('/api/user/history');
      expect(res.status).toBe(200);
      const body = (await res.json()) as {
        totalAttempts: number;
        overallAccuracy: number;
        streakDays: number;
        activityMap: { date: string; count: number }[];
      };
      expect(body.totalAttempts).toBe(5);
      // (10 + 20) / 5 / 10 * 100 = 60
      expect(body.overallAccuracy).toBeCloseTo(60, 10);
      expect(body.streakDays).toBe(2);
      expect(body.activityMap).toEqual([
        { date: yesterday, count: 2 },
        { date: today, count: 3 },
      ]);
      // The mastery series moved to the gated GET /analysis/overview --
      // asserted there, and asserted absent here so the paywall cannot
      // silently regress into leaking it again.
      expect(body).not.toHaveProperty('overallDailyMastery');
      expect(body).not.toHaveProperty('subjectHistory');
      expect(subjectId).toBeGreaterThan(0);
    });

    it('does not extend the streak across gap days with no activity', async () => {
      const userId = await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const db = getDb();
      const [{ insertId: subjectId }] = await db.insert(subjectTable).values({ name: 'gap subject', createdAt: new Date() });
      const [{ insertId: groupId }] = await db.insert(conceptGroupTable).values({ name: 'group', subjectId, createdAt: new Date() });
      await db.insert(conceptTable).values({ name: 'concept', conceptGroupId: groupId, numberOfQuestions: 5, createdAt: new Date() });

      const threeDaysAgo = dateNDaysAgo(3);
      const today = dateNDaysAgo(0);
      await db.insert(userStatHistoryTable).values([
        { userId, subjectId, date: threeDaysAgo, weightedMastery: 4, dailyAttempts: 1, dailyCorrect: 5, createdAt: new Date(), updatedAt: new Date() },
        { userId, subjectId, date: today, weightedMastery: 8, dailyAttempts: 1, dailyCorrect: 9, createdAt: new Date(), updatedAt: new Date() },
      ]);

      const res = await app.request('/api/user/history');
      const body = (await res.json()) as { streakDays: number };
      // Not consecutive with today (a 2-day gap in between) -- streak
      // still counts today itself, just doesn't extend past it.
      expect(body.streakDays).toBe(1);
      expect(threeDaysAgo < today).toBe(true);
    });

    it('reports a streak of 0 when the most recent activity is older than yesterday', async () => {
      const userId = await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const db = getDb();
      const [{ insertId: subjectId }] = await db.insert(subjectTable).values({ name: 'stale subject', createdAt: new Date() });
      await db.insert(userStatHistoryTable).values({
        userId,
        subjectId,
        date: dateNDaysAgo(3),
        weightedMastery: 5,
        dailyAttempts: 1,
        dailyCorrect: 5,
        createdAt: new Date(),
        updatedAt: new Date(),
      });

      const res = await app.request('/api/user/history');
      const body = (await res.json()) as { streakDays: number };
      expect(body.streakDays).toBe(0);
    });
  });

  describe('GET /me', () => {
    it('rejects with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdTokenUid).mockResolvedValue(null);
      const res = await app.request('/api/user/me');
      expect(res.status).toBe(401);
    });

    it("returns the caller's own profile", async () => {
      const userId = await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const res = await app.request('/api/user/me');
      expect(res.status).toBe(200);
      const body = (await res.json()) as UserDto;
      expect(body).toMatchObject({
        id: userId,
        firebaseUid: 'fixture-uid',
        email: 'fixture-user@example.com',
        name: 'fixture user',
      });
    });

    it('sends exactly what the OpenAPI document describes', async () => {
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const body: unknown = await (await app.request('/api/user/me')).json();

      const parsed = userSchema.safeParse(body);
      expect(parsed.error?.issues ?? []).toEqual([]);
      expect(parsed.success).toBe(true);
      expect(Object.keys(body as object).sort()).toEqual([
        'avatar',
        'createdAt',
        'email',
        'firebaseUid',
        'id',
        'lastLoginAt',
        'lifetimePoints',
        'name',
        'totalPoints',
        'updatedAt',
      ]);
    });
  });

  describe('PUT /me', () => {
    const putMe = (name: string) =>
      app.request('/api/user/me', {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name }),
      });

    it('rejects with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdTokenUid).mockResolvedValue(null);
      const res = await putMe('New Name');
      expect(res.status).toBe(401);
    });

    it('updates the name and returns the updated profile', async () => {
      const userId = await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const res = await putMe('Updated Name');
      expect(res.status).toBe(200);
      const body = (await res.json()) as UserDto;
      expect(body).toMatchObject({ id: userId, name: 'Updated Name' });

      const rows = await getDb().select().from(userTable).where(eq(userTable.id, userId));
      expect(rows[0].name).toBe('Updated Name');
    });

    it('trims surrounding whitespace', async () => {
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const res = await putMe('  Spacey Name  ');
      const body = (await res.json()) as UserDto;
      expect(body.name).toBe('Spacey Name');
    });

    it('rejects a whitespace-only name with 400', async () => {
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const res = await putMe('   ');
      expect(res.status).toBe(400);
    });

    it('rejects a name over 255 characters with 400', async () => {
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const res = await putMe('a'.repeat(256));
      expect(res.status).toBe(400);
    });

    it("does not affect another user's row", async () => {
      const userId = await seedUser();
      const [{ insertId: otherId }] = await getDb()
        .insert(userTable)
        .values({ firebaseUid: 'other-uid', email: 'other@example.com', name: 'Other Name' });
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      await putMe('My New Name');

      const rows = await getDb().select().from(userTable).where(eq(userTable.id, otherId));
      expect(rows[0].name).toBe('Other Name');
      const mine = await getDb().select().from(userTable).where(eq(userTable.id, userId));
      expect(mine[0].name).toBe('My New Name');
    });
  });

  /**
   * The admin grant, which had no test of its own until 2026-12-11 --
   * the day its stored plan code changed from `monthly` to `grant` and
   * the admin page started choosing a length.
   */
  describe('PUT /:id/subscription', () => {
    const DAY_MS = 24 * 60 * 60 * 1000;

    const putSubscription = (id: number | string, body: unknown) =>
      app.request(`/api/user/${id}/subscription`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      });

    const periodsOf = (userId: number) =>
      getDb().select().from(userSubscriptionTable).where(eq(userSubscriptionTable.userId, userId));

    /** Days from now to `iso`, rounded -- the figure the admin asked for. */
    const daysFromNow = (iso: string) =>
      Math.round((new Date(iso).getTime() - Date.now()) / DAY_MS);

    it('grants 30 days by default, stored under the grant plan code', async () => {
      const userId = await seedUser();

      const res = await putSubscription(userId, { active: true });
      expect(res.status).toBe(200);
      const body = (await res.json()) as { active: boolean; plan: string; expiresAt: string };

      // Not `monthly`. A code that is for sale would put a price and a
      // charge date behind a period nobody paid for, and would make
      // storedEndIncludesGrace subtract a grace that is not there.
      expect(body).toMatchObject({ active: true, plan: GRANT_PLAN_CODE });
      expect(daysFromNow(body.expiresAt)).toBe(DEFAULT_GRANT_DAYS);

      const [period] = await periodsOf(userId);
      expect(period.plan).toBe(GRANT_PLAN_CODE);
      expect(period.status).toBe('active');
      // What tells a granted period from a bought one, and what a
      // backfill would have to key off.
      expect(period.provider).toBeNull();
    });

    it('is not a plan anyone can be charged for', async () => {
      // The other half of the same decision: the code the grant is
      // stored under is absent from the sale catalog, so checkout cannot
      // accept it however it is asked for.
      const userId = await seedUser();
      await putSubscription(userId, { active: true });
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const res = await app.request('/api/payment/checkout', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ plan: GRANT_PLAN_CODE }),
      });
      // UNKNOWN_PLAN rather than a validation error: the body schema
      // takes any string, and it is the catalog lookup that refuses --
      // which is the guard that keeps working if the schema is widened.
      expect(res.status).toBe(404);
      expect(await res.json()).toMatchObject({ code: 'UNKNOWN_PLAN' });
    });

    it('honours the length the admin asked for', async () => {
      const userId = await seedUser();

      const body = (await (
        await putSubscription(userId, { active: true, days: 90 })
      ).json()) as { expiresAt: string };

      expect(daysFromNow(body.expiresAt)).toBe(90);
    });

    it('changes nothing for a user who is already covered, and says so', async () => {
      // Granting is idempotent -- it answers "make sure this user has
      // access", so it cannot lengthen a live period. The response is
      // then the period they already had, which is what lets the admin
      // page tell the difference instead of reporting a 90-day grant it
      // did not make.
      const userId = await seedUser();
      const first = (await (
        await putSubscription(userId, { active: true, days: 10 })
      ).json()) as { expiresAt: string };

      const second = (await (
        await putSubscription(userId, { active: true, days: 90 })
      ).json()) as { expiresAt: string };

      expect(second.expiresAt).toBe(first.expiresAt);
      expect(daysFromNow(second.expiresAt)).toBe(10);
      expect(await periodsOf(userId)).toHaveLength(1);
    });

    it('grants a fresh period once an earlier one has lapsed', async () => {
      const userId = await seedUser();
      await getDb().insert(userSubscriptionTable).values({
        userId,
        plan: GRANT_PLAN_CODE,
        status: 'active',
        currentPeriodStart: new Date(Date.now() - 60 * DAY_MS),
        currentPeriodEnd: new Date(Date.now() - DAY_MS),
        createdAt: new Date(),
      });

      const body = (await (
        await putSubscription(userId, { active: true })
      ).json()) as { active: boolean; expiresAt: string };

      expect(body.active).toBe(true);
      expect(daysFromNow(body.expiresAt)).toBe(DEFAULT_GRANT_DAYS);
      // The lapsed row is closed rather than left `active`, which is what
      // unique_active_subscription requires.
      const periods = await periodsOf(userId);
      expect(periods).toHaveLength(2);
      expect(periods.filter((p) => p.status === 'active')).toHaveLength(1);
    });

    it('revokes by cancelling the period, keeping it as history', async () => {
      const userId = await seedUser();
      await putSubscription(userId, { active: true });

      const res = await putSubscription(userId, { active: false });
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ active: false, plan: null, expiresAt: null });

      // Cancelled, not deleted: the row is the record that they ever had
      // access at all.
      const [period] = await periodsOf(userId);
      expect(period.status).toBe('cancelled');
    });

    it('rejects a days value outside the accepted range', async () => {
      const userId = await seedUser();

      expect((await putSubscription(userId, { active: true, days: 0 })).status).toBe(400);
      expect((await putSubscription(userId, { active: true, days: 3651 })).status).toBe(400);
      expect(await periodsOf(userId)).toHaveLength(0);
    });

    it('404s an unknown user', async () => {
      expect((await putSubscription(999999, { active: true })).status).toBe(404);
    });

    it('rejects a non-admin caller', async () => {
      const userId = await seedUser();

      vi.mocked(verifyIdToken).mockResolvedValue(null);
      expect((await putSubscription(userId, { active: true })).status).toBe(401);

      vi.mocked(verifyIdToken).mockResolvedValue('someone-else@example.com');
      expect((await putSubscription(userId, { active: true })).status).toBe(403);

      expect(await periodsOf(userId)).toHaveLength(0);
    });
  });

  describe('PUT /:id/points', () => {
    const putPoints = (id: number | string, body: unknown) =>
      app.request(`/api/user/${id}/points`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      });

    const seedWithPoints = async (totalPoints: number, lifetimePoints: number) => {
      const [{ insertId }] = await getDb().insert(userTable).values({
        firebaseUid: `points-${Math.random().toString(36).slice(2)}`,
        totalPoints,
        lifetimePoints,
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      return insertId;
    };

    const readUser = async (id: number) => {
      const [row] = await getDb().select().from(userTable).where(eq(userTable.id, id));
      return row;
    };

    it('credits both balances and writes a reconcilable ledger row', async () => {
      const userId = await seedWithPoints(50, 200);

      const res = await putPoints(userId, { delta: 100 });

      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ totalPoints: 150, lifetimePoints: 300, delta: 100 });

      const user = await readUser(userId);
      expect(user.totalPoints).toBe(150);
      // Earning raises both, same as reply.ts.
      expect(user.lifetimePoints).toBe(300);

      // The ledger is the point of doing this through an endpoint rather
      // than with an UPDATE by hand: SUM(amount) has to keep matching the
      // balance, and balanceAfter has to be the balance as of this row.
      const ledger = await getDb()
        .select()
        .from(pointTransactionTable)
        .where(eq(pointTransactionTable.userId, userId));
      expect(ledger).toHaveLength(1);
      expect(ledger[0].type).toBe('ADMIN_ADJUST');
      expect(ledger[0].amount).toBe(100);
      expect(ledger[0].balanceAfter).toBe(150);
    });

    // lifetimePoints backs the leaderboard and only ever increases, so a
    // debit must leave it alone -- the same split store.ts relies on.
    it('debits only the spendable balance', async () => {
      const userId = await seedWithPoints(500, 900);

      const res = await putPoints(userId, { delta: -200 });

      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ totalPoints: 300, lifetimePoints: 900, delta: -200 });

      const user = await readUser(userId);
      expect(user.totalPoints).toBe(300);
      expect(user.lifetimePoints).toBe(900);

      const ledger = await getDb()
        .select()
        .from(pointTransactionTable)
        .where(eq(pointTransactionTable.userId, userId));
      expect(ledger[0].amount).toBe(-200);
      expect(ledger[0].balanceAfter).toBe(300);
    });

    // total_points is INT UNSIGNED: without this check the UPDATE itself
    // fails, which surfaces as a 500 instead of a usable message.
    it('refuses a debit that would go negative, changing nothing', async () => {
      const userId = await seedWithPoints(30, 30);

      const res = await putPoints(userId, { delta: -31 });

      expect(res.status).toBe(400);
      expect(await res.json()).toMatchObject({ code: 'INSUFFICIENT_POINTS' });

      const user = await readUser(userId);
      expect(user.totalPoints).toBe(30);
      const ledger = await getDb()
        .select()
        .from(pointTransactionTable)
        .where(eq(pointTransactionTable.userId, userId));
      expect(ledger).toHaveLength(0);
    });

    // Zeroing a balance exactly is the common case for setting up a test,
    // and is the boundary the check above must not reject.
    it('allows a debit down to exactly zero', async () => {
      const userId = await seedWithPoints(30, 30);

      const res = await putPoints(userId, { delta: -30 });

      expect(res.status).toBe(200);
      expect((await readUser(userId)).totalPoints).toBe(0);
    });

    it('rejects a zero or out-of-range delta', async () => {
      const userId = await seedWithPoints(10, 10);

      for (const delta of [0, 1_000_001, -1_000_001, 1.5]) {
        expect((await putPoints(userId, { delta })).status).toBe(400);
      }
      expect((await readUser(userId)).totalPoints).toBe(10);
    });

    it('404s an unknown user', async () => {
      expect((await putPoints(999999, { delta: 10 })).status).toBe(404);
    });

    // A balance is worth real things (store redemptions, leaderboard
    // rank), so this must not be reachable by an ordinary signed-in user.
    it('rejects a non-admin caller', async () => {
      const userId = await seedWithPoints(10, 10);

      vi.mocked(verifyIdToken).mockResolvedValue(null);
      expect((await putPoints(userId, { delta: 10 })).status).toBe(401);

      vi.mocked(verifyIdToken).mockResolvedValue('someone-else@example.com');
      expect((await putPoints(userId, { delta: 10 })).status).toBe(403);

      expect((await readUser(userId)).totalPoints).toBe(10);
    });
  });

  /**
   * The two admin per-user views.
   *
   * What these pin, beyond the shapes: that they report *another* user's
   * record (the point of the endpoints), that they do it through the
   * admin allowlist rather than requireUser, and that the subject of the
   * view needs no subscription of their own -- the three sections behind
   * GET /api/analysis/overview are reported whatever they have bought,
   * because this is support and moderation rather than a feature being
   * handed out.
   */
  describe('admin per-user views', () => {
    const DAY_MS = 24 * 60 * 60 * 1000;
    const daysAgo = (n: number) => new Date(Date.now() - n * DAY_MS);
    const dateOnly = (d: Date) => d.toISOString().slice(0, 10);

    // Deliberately not `seedUser`: that one is the caller requireUser
    // resolves, and the whole question here is whether an admin can read
    // somebody who is not them.
    const seedSubject = async (uid = 'subject-uid') => {
      const [{ insertId }] = await getDb().insert(userTable).values({
        firebaseUid: uid,
        email: `${uid}@example.com`,
        name: 'subject user',
        totalPoints: 120,
        lifetimePoints: 300,
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      return insertId;
    };

    let speciesSeq = 0;

    const seedOwnedGuardian = async (
      userId: number,
      { level = 1, xp = 0, withCategory = true } = {}
    ) => {
      const db = getDb();
      speciesSeq += 1;
      const categoryName = `公益類別 ${speciesSeq}`;
      const categoryId = withCategory
        ? (
            await db.insert(charityCategoryTable).values({
              code: `cause-${speciesSeq}`,
              name: categoryName,
              sortOrder: 0,
              isActive: true,
              createdAt: new Date(),
              updatedAt: new Date(),
            })
          )[0].insertId
        : null;
      const [{ insertId: speciesId }] = await db.insert(guardianTable).values({
        code: `species-${speciesSeq}`,
        name: `蛋 ${speciesSeq}`,
        cost: 20,
        sortOrder: 0,
        isActive: true,
        categoryId,
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      await db.insert(userGuardianTable).values({
        userId,
        guardianId: speciesId,
        level,
        xp,
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      return { speciesId, categoryId, categoryName };
    };

    describe('GET /:id/analysis', () => {
      const seedLearningRecord = async (userId: number) => {
        const db = getDb();
        const [{ insertId: subjectId }] = await db
          .insert(subjectTable)
          .values({ name: '數學', createdAt: new Date() });
        const [{ insertId: groupId }] = await db
          .insert(conceptGroupTable)
          .values({ name: 'fixture group', subjectId, createdAt: new Date() });
        const [{ insertId: conceptId }] = await db
          .insert(conceptTable)
          .values({ name: '二次函數', conceptGroupId: groupId, numberOfQuestions: 4, createdAt: new Date() });
        await db.insert(userConceptStatTable).values({
          userId,
          conceptId,
          mastery: 6,
          attemptCount: 10,
          // Far enough back that the retention curve puts this concept in
          // the high-risk band, so the section has something to report.
          lastAttemptAt: daysAgo(30),
          createdAt: new Date(),
          updatedAt: new Date(),
        });
        await db.insert(userStatHistoryTable).values({
          userId,
          subjectId,
          date: dateOnly(daysAgo(0)),
          weightedMastery: 6,
          dailyAttempts: 3,
          dailyCorrect: 24,
          createdAt: new Date(),
          updatedAt: new Date(),
        });
        return { subjectId, groupId, conceptId };
      };

      it('rejects a caller with no valid identity, and a non-admin one', async () => {
        const subjectId = await seedSubject();

        vi.mocked(verifyIdToken).mockResolvedValue(null);
        expect((await app.request(`/api/user/${subjectId}/analysis`)).status).toBe(401);

        vi.mocked(verifyIdToken).mockResolvedValue('someone-else@example.com');
        expect((await app.request(`/api/user/${subjectId}/analysis`)).status).toBe(403);
      });

      it('404s an unknown id, and a non-numeric one rather than erroring on it', async () => {
        expect((await app.request('/api/user/999999/analysis')).status).toBe(404);
        expect((await app.request('/api/user/not-a-number/analysis')).status).toBe(404);
      });

      it("reports another user's stats, history and all three analysis sections", async () => {
        const userId = await seedSubject();
        const { subjectId, groupId, conceptId } = await seedLearningRecord(userId);

        const res = await app.request(`/api/user/${userId}/analysis`);
        expect(res.status).toBe(200);
        const body = (await res.json()) as z.infer<typeof getUserAnalysisResponseSchema>;

        expect(body.user).toMatchObject({
          id: userId,
          email: 'subject-uid@example.com',
          totalPoints: 120,
          lifetimePoints: 300,
        });

        expect(body.stats).toHaveLength(1);
        expect(body.stats[0]).toMatchObject({ id: subjectId, name: '數學' });
        expect(body.stats[0].conceptGroup).toEqual([
          { id: groupId, name: 'fixture group', mastery: 6, numberOfQuestions: 4 },
        ]);

        expect(body.history.totalAttempts).toBe(3);
        // 24 / 3 / 10 * 100
        expect(body.history.overallAccuracy).toBeCloseTo(80, 10);
        expect(body.history.activityMap).toEqual([{ date: dateOnly(daysAgo(0)), count: 3 }]);

        expect(body.overview.progress.overall.at(-1)).toEqual({
          date: dateOnly(daysAgo(0)),
          weightedMastery: 6,
        });
        expect(body.overview.progress.subjects).toMatchObject([
          { subjectId, subjectName: '數學' },
        ]);
        expect(body.overview.forgettingRisk).toMatchObject([
          { conceptId, concept: '二次函數', subject: '數學', mastery: 6, level: 'high' },
        ]);
        // Nothing has been answered, so there is no median to compare --
        // an empty section, not a missing one.
        expect(body.overview.speed).toEqual([]);
      });

      it('does not mix in a second user whose record sits beside it', async () => {
        const userId = await seedSubject();
        await seedLearningRecord(userId);
        const otherId = await seedSubject('other-subject-uid');
        await seedLearningRecord(otherId);

        const body = (await (
          await app.request(`/api/user/${userId}/analysis`)
        ).json()) as z.infer<typeof getUserAnalysisResponseSchema>;

        expect(body.user.id).toBe(userId);
        expect(body.stats).toHaveLength(1);
        expect(body.overview.forgettingRisk).toHaveLength(1);
      });

      it('passes the day ranges through, and rejects one out of range', async () => {
        const userId = await seedSubject();
        await seedLearningRecord(userId);

        const ok = await app.request(`/api/user/${userId}/analysis?progressDays=1&riskLimit=1`);
        expect(ok.status).toBe(200);
        const body = (await ok.json()) as z.infer<typeof getUserAnalysisResponseSchema>;
        expect(body.overview.progress.overall).toHaveLength(1);

        expect((await app.request(`/api/user/${userId}/analysis?progressDays=400`)).status).toBe(400);
        expect((await app.request(`/api/user/${userId}/analysis?riskLimit=101`)).status).toBe(400);
      });

      it('sends exactly what the OpenAPI document describes', async () => {
        const userId = await seedSubject();
        await seedLearningRecord(userId);

        const body: unknown = await (await app.request(`/api/user/${userId}/analysis`)).json();

        const parsed = getUserAnalysisResponseSchema.safeParse(body);
        expect(parsed.error?.issues ?? []).toEqual([]);
        expect(parsed.success).toBe(true);
        expect(Object.keys(body as object).sort()).toEqual([
          'history',
          'overview',
          'stats',
          'user',
        ]);
        expect(Object.keys((body as { overview: object }).overview).sort()).toEqual([
          'forgettingRisk',
          'progress',
          'speed',
        ]);
      });
    });

    describe('GET /:id/guardian', () => {
      it('rejects a caller with no valid identity, and a non-admin one', async () => {
        const userId = await seedSubject();

        vi.mocked(verifyIdToken).mockResolvedValue(null);
        expect((await app.request(`/api/user/${userId}/guardian`)).status).toBe(401);

        vi.mocked(verifyIdToken).mockResolvedValue('someone-else@example.com');
        expect((await app.request(`/api/user/${userId}/guardian`)).status).toBe(403);
      });

      it('404s an unknown id, and a non-numeric one rather than erroring on it', async () => {
        expect((await app.request('/api/user/999999/guardian')).status).toBe(404);
        expect((await app.request('/api/user/not-a-number/guardian')).status).toBe(404);
      });

      it('reports an empty collection for a user who owns nothing', async () => {
        const userId = await seedSubject();

        const res = await app.request(`/api/user/${userId}/guardian`);
        expect(res.status).toBe(200);
        const body = (await res.json()) as z.infer<typeof getUserGuardianResponseSchema>;
        expect(body.data).toEqual([]);
        expect(body.user.id).toBe(userId);
      });

      it("reports that user's guardians only, with the level, XP and category", async () => {
        const userId = await seedSubject();
        const { speciesId, categoryId, categoryName } = await seedOwnedGuardian(userId, {
          level: 2,
          xp: 300,
        });
        const otherId = await seedSubject('other-subject-uid');
        await seedOwnedGuardian(otherId);

        const res = await app.request(`/api/user/${userId}/guardian`);
        expect(res.status).toBe(200);
        const body = (await res.json()) as z.infer<typeof getUserGuardianResponseSchema>;

        expect(body.data).toHaveLength(1);
        expect(body.data[0]).toMatchObject({
          guardianId: speciesId,
          level: 2,
          xp: 300,
          category: { id: categoryId, name: categoryName },
        });
        // The balance is not repeated beside the collection the way
        // GET /api/guardian repeats it -- the user row carries it.
        expect(body).not.toHaveProperty('totalPoints');
        expect(body.user.totalPoints).toBe(120);
      });

      it('reports a null category for a species tied to none, rather than dropping the guardian', async () => {
        const userId = await seedSubject();
        await seedOwnedGuardian(userId, { withCategory: false });

        const body = (await (
          await app.request(`/api/user/${userId}/guardian`)
        ).json()) as z.infer<typeof getUserGuardianResponseSchema>;

        expect(body.data).toHaveLength(1);
        expect(body.data[0].category).toBeNull();
      });

      it('sends exactly what the OpenAPI document describes', async () => {
        const userId = await seedSubject();
        await seedOwnedGuardian(userId, { level: 3, xp: 10 });

        const body: unknown = await (await app.request(`/api/user/${userId}/guardian`)).json();

        const parsed = getUserGuardianResponseSchema.safeParse(body);
        expect(parsed.error?.issues ?? []).toEqual([]);
        expect(parsed.success).toBe(true);
        expect(Object.keys(body as object).sort()).toEqual(['data', 'user']);
        expect(Object.keys((body as { data: object[] }).data[0]).sort()).toEqual([
          'category',
          'code',
          'guardianId',
          'id',
          'level',
          'name',
          'nextLevelXp',
          'xp',
        ]);
      });
    });
  });

  describe('admin auth gate', () => {
    it('rejects a GET with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue(null);

      const res = await app.request('/api/user');
      expect(res.status).toBe(401);
      expect(await res.json()).toMatchObject({
        status: 401,
        name: 'UnauthorizedError',
        code: 'UNAUTHORIZED',
      });
    });

    it('rejects a GET with 403 for a non-admin email', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue('someone-else@example.com');

      const res = await app.request('/api/user');
      expect(res.status).toBe(403);
      expect(await res.json()).toMatchObject({
        status: 403,
        name: 'ForbiddenError',
        code: 'FORBIDDEN',
      });
    });
  });
});
