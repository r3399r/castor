import 'zod-openapi/extend';
import { zValidator } from '@hono/zod-validator';
import { and, asc, desc, eq, inArray, sql } from 'drizzle-orm';
import { Hono } from 'hono';
import { describeRoute, resolver } from 'hono-openapi';
import { z } from 'zod';
import { questionReportTable, questionTable, subjectTable, userTable } from 'src/db/schema';
import { DEFAULT_LIMIT, genPagination, MAX_LIMIT, paginationSchema } from 'src/lib/paginator';
import { TransactionEnv } from 'src/middleware/transaction';
import { UserEnv } from 'src/middleware/requireUser';
import { buildQuestionDtos, questionDetailSchema } from 'src/routes/question';
import { BadRequestError, NotFoundError, TooManyRequestsError } from 'src/model/error';

/**
 * What a user can report about a question, and what each one means to
 * whoever reviews it. The values are the DDL's; the labels a user picks
 * from are the frontend's.
 *
 * Kept as a list here rather than a column constraint for the reason in
 * the DDL: adding a kind must not be an ALTER on a table holding
 * user-submitted text. The cost is that the two copies can drift, so the
 * regression suite pins this set.
 */
export const QUESTION_REPORT_KINDS = ['ANSWER', 'CONTENT', 'EXPLANATION', 'DISPLAY', 'OTHER'] as const;

/**
 * How many open reports one user may have at a time.
 *
 * Not rate limiting in the usual sense -- it is a cap on the queue a
 * single account can create. Twenty is well past what honest use reaches
 * (a report needs a question you answered and a defect you spotted) and
 * low enough that a scripted loop stops being worth running. Closing
 * reports frees the allowance, so a prolific reporter is never
 * permanently blocked.
 */
export const MAX_OPEN_REPORTS_PER_USER = 20;

/**
 * The review states, and the only values the admin route will write.
 *
 * `open` is in the list on purpose: a report closed by mistake has to be
 * reopenable, and the alternative -- filing a second one on the user's
 * behalf -- would both lose the original timestamp and credit the wrong
 * person. Reopening also puts the row back under the "one open report
 * per user per question" index, so an admin cannot reopen one while a
 * newer open report for the same pair exists; that is the index doing
 * its job rather than a case to work around.
 */
export const QUESTION_REPORT_STATUSES = ['open', 'resolved', 'rejected'] as const;

/**
 * The request.
 *
 * `questionId` is all the client sends about the question: `parentId` and
 * `subjectId` are read off the question row by the handler. A client that
 * supplied them could file a report against a subject the question does
 * not belong to, and nothing downstream would notice -- the row would
 * simply be counted under the wrong subject forever.
 *
 * `detail` is required for OTHER and optional for the four named kinds.
 * Requiring an essay every time is how a report button stops being used;
 * accepting a bare OTHER is how you get a queue of reports that say
 * nothing.
 */
export const questionReportBodySchema = z
  .object({
    questionId: z.coerce.number().int().positive(),
    kind: z.enum(QUESTION_REPORT_KINDS),
    detail: z.string().trim().min(1).max(1000).optional(),
  })
  .refine((body) => body.kind !== 'OTHER' || body.detail !== undefined, {
    message: 'detail is required when kind is OTHER',
    path: ['detail'],
  });

export const questionReportSchema = z
  .object({
    id: z.number().int(),
    questionId: z
      .number()
      .int()
      .describe('The sub-question reported, not the 題組 parent -- as sent'),
    kind: z.enum(QUESTION_REPORT_KINDS),
    detail: z.string().nullable(),
    status: z
      .string()
      .describe("Always `open` here -- this response is the report that was just filed"),
    createdAt: z.string().describe('ISO 8601'),
  })
  .openapi({ ref: 'QuestionReport' });

const createDoc = describeRoute({
  summary: 'Report a problem with one question',
  description:
    'Behind requireUser. Filed from the 作答記錄 page, so the caller is reporting a question they have an attempt on -- though that is not enforced: a question is either defective or it is not, and requiring an attempt would only mean the report arrives later. `parentId` and `subjectId` come from the question row, not from the caller. At most one **open** report per user per question (ALREADY_REPORTED) and at most ' +
    `${MAX_OPEN_REPORTS_PER_USER} open reports per user (TOO_MANY_OPEN_REPORTS); closing one frees the allowance.`,
  tags: ['question-report'],
  responses: {
    201: {
      description: 'The report as filed',
      content: { 'application/json': { schema: resolver(questionReportSchema) } },
    },
    400: {
      description:
        'Malformed body, `detail` missing for kind OTHER, or an open report already exists for this question (ALREADY_REPORTED)',
    },
    401: { description: 'No valid identity' },
    404: { description: 'No such question' },
    429: { description: 'TOO_MANY_OPEN_REPORTS -- too many of this user\'s reports are still open' },
  },
});

export const questionReport = new Hono<UserEnv>().post(
  '/',
  createDoc,
  zValidator('json', questionReportBodySchema),
  async (c) => {
    const db = c.get('db');
    const user = c.get('user');
    const { questionId, kind, detail } = c.req.valid('json');
    console.log(`POST /api/question-report userId=${user.id} questionId=${questionId} kind=${kind}`);

    // The question is looked up before anything else, and both of its
    // denormalised columns are taken from here. `enabled` is deliberately
    // not checked: a question withdrawn after the user answered it is
    // still in their 作答記錄, and a report on it is still worth having.
    const [question] = await db
      .select({
        id: questionTable.id,
        parentId: questionTable.parentId,
        subjectId: questionTable.subjectId,
      })
      .from(questionTable)
      .where(eq(questionTable.id, questionId));
    if (question === undefined) throw new NotFoundError(`question ${questionId} not found`);

    // The UNIQUE index on the generated column is what actually enforces
    // this; the check is here so a double-tapped button is told what
    // happened instead of getting the driver's duplicate-key error as a
    // 500. A genuine race still lands on the index, which is the same
    // trade the rest of this API makes (see store.ts's ALREADY_OWNED).
    const [existing] = await db
      .select({ id: questionReportTable.id })
      .from(questionReportTable)
      .where(
        and(
          eq(questionReportTable.userId, user.id),
          eq(questionReportTable.questionId, questionId),
          eq(questionReportTable.status, 'open')
        )
      );
    if (existing !== undefined)
      throw new BadRequestError(`question ${questionId} already reported`, 'ALREADY_REPORTED');

    const [{ open }] = await db
      .select({ open: sql<number>`count(*)` })
      .from(questionReportTable)
      .where(and(eq(questionReportTable.userId, user.id), eq(questionReportTable.status, 'open')));
    if (open >= MAX_OPEN_REPORTS_PER_USER)
      throw new TooManyRequestsError(
        `${open} reports already open for user ${user.id}`,
        'TOO_MANY_OPEN_REPORTS'
      );

    const createdAt = new Date();
    const [inserted] = await db.insert(questionReportTable).values({
      userId: user.id,
      questionId,
      parentId: question.parentId,
      subjectId: question.subjectId,
      kind,
      detail: detail ?? null,
      status: 'open',
      createdAt,
      updatedAt: createdAt,
    });

    return c.json(
      {
        id: inserted.insertId,
        questionId,
        kind,
        detail: detail ?? null,
        status: 'open',
        createdAt: createdAt.toISOString(),
      } satisfies z.infer<typeof questionReportSchema>,
      201
    );
  }
);

/**
 * The admin side: the review queue and the one write that closes a row.
 *
 * A separate Hono app rather than more routes on the one above, because
 * the two halves are gated differently and the gate belongs to the
 * mount, not to an `if` in a handler. It is mounted at
 * `/api/question-report/review` behind `requireAdmin` -- not `adminAuth`,
 * which lets every GET through, and this listing names which user
 * reported what.
 *
 * `requireUser` is deliberately *not* in its chain either, even though
 * an admin is normally also a user: `ADMIN_EMAILS` is a Firebase-token
 * allowlist and carries no `user` row, so an admin who has never signed
 * into the app itself would be refused by it. The regression suite
 * reviews reports with no user row on purpose, so that stays true.
 */
export const questionReportReviewQuerySchema = z.object({
  limit: z.coerce.number().int().positive().max(MAX_LIMIT).optional().default(DEFAULT_LIMIT),
  offset: z.coerce.number().int().min(0).optional().default(0),
  // Defaults to the queue rather than to everything: the page exists to
  // work through what is open, and "all" is the deliberate click.
  status: z.enum([...QUESTION_REPORT_STATUSES, 'all']).optional().default('open'),
});

export const questionReportStatusBodySchema = z.object({
  status: z.enum(QUESTION_REPORT_STATUSES),
});

export const questionReportReviewEntrySchema = z
  .object({
    id: z.number().int(),
    kind: z.enum(QUESTION_REPORT_KINDS),
    detail: z.string().nullable(),
    status: z.enum(QUESTION_REPORT_STATUSES),
    createdAt: z.string().nullable().describe('ISO 8601'),
    handledAt: z
      .string()
      .nullable()
      .describe('ISO 8601. Null while open -- set when the status last left `open`'),
    reporter: z
      .object({
        id: z.number().int(),
        email: z.string().nullable(),
        name: z.string().nullable(),
      })
      .describe(
        'Who filed it. Named rather than anonymised because a reviewer needs to recognise a user filing nonsense, and because a report worth replying to has somebody to reply to'
      ),
    subject: z.object({ id: z.number().int(), name: z.string() }),
    question: questionDetailSchema
      .nullable()
      .describe(
        'The reported sub-question with its answer and options -- the reviewer is checking exactly that. Null when the question has since been deleted, which leaves the report readable rather than hiding it'
      ),
    parentQuestion: questionDetailSchema
      .nullable()
      .describe("The 題組 passage, when the report is against one of its sub-questions"),
  })
  .openapi({ ref: 'QuestionReportReviewEntry' });

export const getQuestionReportReviewResponseSchema = z.object({
  data: z.array(questionReportReviewEntrySchema),
  paginate: paginationSchema,
  openTotal: z
    .number()
    .int()
    .describe(
      'How many reports are open in total, whatever this page is filtered to -- so the queue size stays visible while reading the resolved ones'
    ),
});

export const putQuestionReportStatusResponseSchema = z.object({
  id: z.number().int(),
  status: z.enum(QUESTION_REPORT_STATUSES),
  handledAt: z.string().nullable().describe('ISO 8601, null when the status is back to `open`'),
});

const reviewListDoc = describeRoute({
  summary: 'The review queue',
  description:
    'Behind requireAdmin. Defaults to the open reports, oldest first -- a queue, so the one waiting longest is at the top. `status=all` lists every report, newest first, which is the shape for reading back what has been handled. Each row carries the reported sub-question (with its answer) and the 題組 passage it belongs to, so a reviewer can judge without opening /admin/question.',
  tags: ['question-report'],
  responses: {
    200: {
      description: 'One page of reports',
      content: {
        'application/json': { schema: resolver(getQuestionReportReviewResponseSchema) },
      },
    },
    400: { description: 'limit beyond the cap, or an unknown status' },
    401: { description: 'No valid identity' },
    403: { description: 'Signed in, but not on the admin allowlist' },
  },
});

const reviewStatusDoc = describeRoute({
  summary: "Set one report's status",
  description:
    'Behind requireAdmin. `resolved` means the question was fixed or confirmed correct, `rejected` means it is not a defect, and `open` puts a mistakenly-closed report back in the queue. `handledAt` is set when the status leaves `open` and cleared when it returns -- there is no separate audit trail, so this is deliberately the only field that moves. Reopening can fail (400) when the same user already has a newer open report on that question: the database holds one open report per user per question.',
  tags: ['question-report'],
  responses: {
    200: {
      description: 'The report as saved',
      content: {
        'application/json': { schema: resolver(putQuestionReportStatusResponseSchema) },
      },
    },
    400: { description: 'Unknown status, or reopening would duplicate an open report' },
    401: { description: 'No valid identity' },
    403: { description: 'Signed in, but not on the admin allowlist' },
    404: { description: 'No such report' },
  },
});

export const questionReportReview = new Hono<TransactionEnv>()
  .get('/', reviewListDoc, zValidator('query', questionReportReviewQuerySchema), async (c) => {
    const db = c.get('db');
    const { limit, offset, status } = c.req.valid('query');
    console.log(`GET /api/question-report/review status=${status} limit=${limit} offset=${offset}`);

    const where = status === 'all' ? undefined : eq(questionReportTable.status, status);

    // Oldest first while reading the queue, newest first when reading
    // history: the open list is work to do, and the one that has waited
    // longest is the one to do next.
    const rows = await db
      .select()
      .from(questionReportTable)
      .where(where)
      .orderBy(status === 'all' ? desc(questionReportTable.id) : asc(questionReportTable.id))
      .limit(limit)
      .offset(offset);

    const [{ total }] = await db
      .select({ total: sql<number>`count(*)` })
      .from(questionReportTable)
      .where(where);

    // Counted separately from `total` so the queue size is still on
    // screen while the resolved ones are being read.
    const [{ openTotal }] = await db
      .select({ openTotal: sql<number>`count(*)` })
      .from(questionReportTable)
      .where(eq(questionReportTable.status, 'open'));

    if (rows.length === 0)
      return c.json({
        data: [],
        paginate: genPagination(total, limit, offset),
        openTotal,
      } satisfies z.infer<typeof getQuestionReportReviewResponseSchema>);

    const questionIds = [
      ...new Set(rows.flatMap((r) => [r.questionId, ...(r.parentId ? [r.parentId] : [])])),
    ];
    const userIds = [...new Set(rows.map((r) => r.userId))];
    const subjectIds = [...new Set(rows.map((r) => r.subjectId))];
    const [questionDtoById, reporters, subjects] = await Promise.all([
      buildQuestionDtos(db, questionIds),
      db
        .select({ id: userTable.id, email: userTable.email, name: userTable.name })
        .from(userTable)
        .where(inArray(userTable.id, userIds)),
      db
        .select({ id: subjectTable.id, name: subjectTable.name })
        .from(subjectTable)
        .where(inArray(subjectTable.id, subjectIds)),
    ]);
    const reporterById = new Map(reporters.map((r) => [r.id, r]));
    const subjectById = new Map(subjects.map((s) => [s.id, s]));

    // A field at a time, no spread: TypeScript's excess-property check
    // does not look through a spread, which is how columns nobody meant
    // to publish have reached clients before. See BACKEND.md.
    const data = rows.map((row) => {
      const reporter = reporterById.get(row.userId);
      const subject = subjectById.get(row.subjectId);
      return {
        id: row.id,
        kind: row.kind as (typeof QUESTION_REPORT_KINDS)[number],
        detail: row.detail,
        status: row.status as (typeof QUESTION_REPORT_STATUSES)[number],
        createdAt: row.createdAt?.toISOString() ?? null,
        handledAt: row.handledAt?.toISOString() ?? null,
        // The foreign keys make both of these present in practice. They
        // are defaulted rather than asserted so a row whose reporter or
        // subject was removed behind the constraint still renders as a
        // report instead of throwing the whole page away.
        reporter: reporter ?? { id: row.userId, email: null, name: null },
        subject: subject ?? { id: row.subjectId, name: '—' },
        question: questionDtoById.get(row.questionId) ?? null,
        parentQuestion: row.parentId ? questionDtoById.get(row.parentId) ?? null : null,
      };
    });

    return c.json({
      data,
      paginate: genPagination(total, limit, offset),
      openTotal,
    } satisfies z.infer<typeof getQuestionReportReviewResponseSchema>);
  })
  .put(
    '/:id/status',
    reviewStatusDoc,
    zValidator('json', questionReportStatusBodySchema),
    async (c) => {
      const db = c.get('db');
      const id = Number(c.req.param('id'));
      const { status } = c.req.valid('json');
      console.log(`PUT /api/question-report/review/${id}/status status=${status}`);

      const [found] = await db
        .select({ id: questionReportTable.id })
        .from(questionReportTable)
        .where(eq(questionReportTable.id, id));
      if (found === undefined) throw new NotFoundError(`question report ${id} not found`);

      // Cleared on the way back to `open` so the column never claims a
      // closed report that is sitting in the queue.
      const handledAt = status === 'open' ? null : new Date();
      await db
        .update(questionReportTable)
        .set({ status, handledAt, updatedAt: new Date() })
        .where(eq(questionReportTable.id, id));

      return c.json({
        id,
        status,
        handledAt: handledAt?.toISOString() ?? null,
      } satisfies z.infer<typeof putQuestionReportStatusResponseSchema>);
    }
  );
