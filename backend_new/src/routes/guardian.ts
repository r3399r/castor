/**
 * For a side effect, and for the `.openapi({ ref })` calls below: it
 * teaches zod the method, both at the type level and at runtime.
 *
 * Imported per file rather than once somewhere central because
 * `.openapi()` runs while this module is being evaluated, so the patch
 * has to be in place before that -- relying on another module importing
 * it first would make the generated document depend on app.ts's import
 * order. It costs 13 bytes in the Lambda bundle: zod-openapi is already
 * there, pulled in by hono-openapi's resolver.
 */
import 'zod-openapi/extend';
import { zValidator } from '@hono/zod-validator';
import { and, eq, sql } from 'drizzle-orm';
import { Hono } from 'hono';
import { describeRoute, resolver } from 'hono-openapi';
import { z } from 'zod';
import {
  charityCategoryTable,
  guardianTable,
  pointTransactionTable,
  userGuardianTable,
  userTable,
} from 'src/db/schema';
import { LEVEL_XP_THRESHOLDS, MAX_LEVEL, investmentXp, nextLevelXp } from 'src/lib/guardianLevel';
import { hasPaidAccess } from 'src/lib/subscription';
import { BadRequestError, NotFoundError } from 'src/model/error';
import { UserEnv } from 'src/middleware/requireUser';

export const investBodySchema = z.object({ points: z.number().int().positive() });

const categorySchema = z.object({ id: z.number().int(), name: z.string() });

/**
 * A guardian as this API reports it.
 *
 * A schema rather than a hand-written type, because it is the single
 * description of the response: the handler's return is checked against
 * it, the OpenAPI document is generated from it, and the DTO type below
 * is inferred from it. A type beside a separately written document is two
 * things that drift.
 *
 * `.describe()` is not a comment -- it reaches the generated document,
 * and so reaches whoever writes a client against it.
 */
export const guardianSchema = z.object({
  id: z.number().int(),
  guardianId: z.number().int(),
  code: z.string(),
  name: z.string(),
  level: z.number().int(),
  xp: z.number().int(),
  nextLevelXp: z
    .number()
    .int()
    .nullable()
    .describe('XP this guardian still needs for its next level, or null at the maximum'),
  /**
   * Null for a species tied to no category -- which is what VIP is, and
   * what lets its owner direct the donation at any category.
   *
   * Carried here because the LV5 donation screen is per guardian: it has to
   * list that category's organisations. It is also what the card's eyebrow
   * prints -- a `theme` column used to, holding a copy of this name, and
   * was dropped on 2026-11-21.
   */
  category: categorySchema
    .nullable()
    .describe('The public-interest category this species supports, or null for one tied to none'),
}).openapi({ ref: 'Guardian' });

export const getGuardianResponseSchema = z.object({
  data: z.array(guardianSchema),
  totalPoints: z.number().int(),
});

export const postGuardianInvestResponseSchema = z.object({
  guardian: guardianSchema,
  totalPoints: z.number().int(),
  xpGained: z.number().int().describe('XP actually granted, growth bonus included'),
});

type GuardianDto = z.infer<typeof guardianSchema>;

type Db = UserEnv['Variables']['db'];

/**
 * The OpenAPI entries for the two routes below.
 *
 * Hoisted out of the route definitions so the handlers keep their own
 * indentation and the route lines stay one line each; `describeRoute` is
 * middleware, so where it is constructed makes no difference.
 */
const listDoc = describeRoute({
  summary: "List the caller's guardians",
  description: "Every guardian this user owns, with the caller's point balance.",
  tags: ['guardian'],
  responses: {
    200: {
      description: 'The guardians and the balance',
      content: { 'application/json': { schema: resolver(getGuardianResponseSchema) } },
    },
  },
});

const investDoc = describeRoute({
  summary: 'Invest points into a guardian',
  description:
    'Spends the full `points` and adds XP, levelling the guardian up as many times as the XP covers. Paid access earns a growth bonus, which the server decides for itself from the caller\'s entitlement -- the request body cannot ask for it.',
  tags: ['guardian'],
  responses: {
    200: {
      description: 'The guardian after the investment, the new balance, and the XP granted',
      content: { 'application/json': { schema: resolver(postGuardianInvestResponseSchema) } },
    },
    400: { description: 'Already at the maximum level, or not enough points' },
    404: { description: 'No such guardian belongs to this caller' },
  },
});

const toDto = (row: {
  id: number;
  guardianId: number;
  code: string;
  name: string;
  level: number;
  xp: number;
  categoryId: number | null;
  categoryName: string | null;
}): GuardianDto => {
  const { categoryId, categoryName, ...rest } = row;
  return {
    ...rest,
    nextLevelXp: nextLevelXp(rest.level),
    category:
      categoryId !== null && categoryName !== null
        ? { id: categoryId, name: categoryName }
        : null,
  };
};

/**
 * Every guardian one user owns, in whatever order the rows come back --
 * there is no ORDER BY here, and there was none before this was lifted
 * out of the handler below.
 *
 * Exported because GET /api/user/:id/guardian (the admin per-user view)
 * reports the same rows through a different gate: requireAdmin instead of
 * requireUser, since the admin is not the owner and may have no user row
 * of their own at all. A second copy of this query and of `toDto` is the
 * thing being avoided -- it would drift from this one and the two screens
 * would disagree about a level.
 *
 * It takes a userId rather than the request context on purpose: whose
 * guardians these are is the caller's question to answer, and the two
 * callers answer it from different places (the resolved user row here, a
 * path parameter there).
 */
export const loadUserGuardians = async (db: Db, userId: number): Promise<GuardianDto[]> => {
  const rows = await db
    .select({
      id: userGuardianTable.id,
      guardianId: userGuardianTable.guardianId,
      code: guardianTable.code,
      name: guardianTable.name,
      level: userGuardianTable.level,
      xp: userGuardianTable.xp,
      categoryId: charityCategoryTable.id,
      categoryName: charityCategoryTable.name,
    })
    .from(userGuardianTable)
    .innerJoin(guardianTable, eq(guardianTable.id, userGuardianTable.guardianId))
    // Left, not inner: guardian.categoryId is NULL for a species tied to
    // no category, and an inner join would drop that guardian out of the
    // owner's own collection entirely.
    .leftJoin(charityCategoryTable, eq(charityCategoryTable.id, guardianTable.categoryId))
    .where(eq(userGuardianTable.userId, userId));

  return rows.map(toDto);
};

export const guardian = new Hono<UserEnv>()
  .get('/', listDoc, async (c) => {
    const user = c.get('user');
    const db = c.get('db');
    console.log(`GET /api/guardian userId=${user.id}`);

    return c.json({
      data: await loadUserGuardians(db, user.id),
      totalPoints: user.totalPoints,
    } satisfies z.infer<typeof getGuardianResponseSchema>);
  })
  .post('/:id/invest', investDoc, zValidator('json', investBodySchema), async (c) => {
    const id = Number(c.req.param('id'));
    const { points } = c.req.valid('json');
    const user = c.get('user');
    const db = c.get('db');
    console.log(`POST /api/guardian/${id}/invest userId=${user.id} points=${points}`);

    // Scoped to the requesting user, not just the row id -- same 404 (not
    // 403) posture as wrongQuestion.ts, so this never confirms to a
    // caller that a given id belongs to someone else.
    const [existing] = await db
      .select({
        id: userGuardianTable.id,
        level: userGuardianTable.level,
        xp: userGuardianTable.xp,
        guardianId: userGuardianTable.guardianId,
        code: guardianTable.code,
        name: guardianTable.name,
        categoryId: charityCategoryTable.id,
        categoryName: charityCategoryTable.name,
      })
      .from(userGuardianTable)
      .innerJoin(guardianTable, eq(guardianTable.id, userGuardianTable.guardianId))
      // Left, for the same reason as the list above: a species tied to no
      // category must not vanish from its owner's own invest call.
      .leftJoin(charityCategoryTable, eq(charityCategoryTable.id, guardianTable.categoryId))
      .where(and(eq(userGuardianTable.id, id), eq(userGuardianTable.userId, user.id)));
    if (existing === undefined) throw new NotFoundError(`guardian ${id} not found`);
    if (existing.level >= MAX_LEVEL) throw new BadRequestError('guardian is already at max level', 'ALREADY_MAX_LEVEL');
    if (user.totalPoints < points) throw new BadRequestError('insufficient points', 'INSUFFICIENT_POINTS');

    // Paid access earns the growth bonus the box and subscription pages
    // promise. Read here rather than taken from the client: the request
    // body carries only `points`, and the bonus is value being granted,
    // so the only acceptable source is the server's own entitlement
    // lookup. Entitled, not active -- the same question
    // requireSubscription asks, so a cancelled agreement still inside
    // its paid period earns it, and a day pass does too.
    // hasPaidAccess, not findEntitledSubscription: it asks the same
    // question and also answers yes under BETA_MODE, so the beta
    // preview grants the bonus the box page is already showing.
    const xpGained = investmentXp(points, await hasPaidAccess(db, user.id));

    // Every invested point becomes at least 1 xp, plus the bonus above.
    // Levels up as many times as the xp covers in one call (a single
    // large investment can jump multiple levels). Once MAX_LEVEL is
    // reached, any xp beyond the final threshold is simply not tracked
    // further -- there's no level left for it to count toward, and
    // further invests are rejected above once level === MAX_LEVEL, so it
    // could never be spent anyway. The full requested `points` is still
    // deducted regardless (no partial refund for that discarded
    // remainder, and the bonus is never a discount) -- matches this
    // codebase's other spends, which never partially fail once the
    // up-front checks pass.
    let level = existing.level;
    let xp = existing.xp + xpGained;
    while (level < MAX_LEVEL && xp >= LEVEL_XP_THRESHOLDS[level - 1]) {
      xp -= LEVEL_XP_THRESHOLDS[level - 1];
      level++;
    }
    if (level === MAX_LEVEL) xp = 0;

    const now = new Date();
    await db.update(userGuardianTable).set({ level, xp, updatedAt: now }).where(eq(userGuardianTable.id, id));

    // Spending only decrements totalPoints, never lifetimePoints -- same
    // split store.ts's redeem uses, so investing never hurts leaderboard
    // rank.
    const newTotalPoints = user.totalPoints - points;
    await db
      .update(userTable)
      .set({ totalPoints: sql`${userTable.totalPoints} - ${points}`, updatedAt: now })
      .where(eq(userTable.id, user.id));

    await db.insert(pointTransactionTable).values({
      userId: user.id,
      type: 'SPEND_GUARDIAN_INVEST',
      amount: -points,
      balanceAfter: newTotalPoints,
      createdAt: now,
    });

    return c.json({
      guardian: toDto({
        id: existing.id,
        guardianId: existing.guardianId,
        code: existing.code,
        name: existing.name,
        categoryId: existing.categoryId,
        categoryName: existing.categoryName,
        level,
        xp,
      }),
      totalPoints: newTotalPoints,
      // What was actually granted, so the client can state the outcome
      // instead of re-deriving it from a rate it would have to keep in
      // step with the server's rounding.
      xpGained,
    } satisfies z.infer<typeof postGuardianInvestResponseSchema>);
  });
