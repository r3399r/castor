import { eq } from 'drizzle-orm';
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { app } from 'src/app';
import { closeDb, getDb } from 'src/db/client';
import {
  categoryTable,
  conceptGroupTable,
  conceptTable,
  examSubjectTable,
  examTable,
  pendingReplyTable,
  questionConceptTable,
  questionExamTable,
  questionReportTable,
  questionTable,
  replyTable,
  subjectCategoryTable,
  subjectTable,
  userConceptStatTable,
  userStatHistoryTable,
  userTable,
  userWrongQuestionTable,
} from 'src/db/schema';
import { ADMIN_EMAILS } from 'src/middleware/adminAuth';
import {
  getQuestionReportReviewResponseSchema,
  MAX_OPEN_REPORTS_PER_USER,
  QUESTION_REPORT_KINDS,
  QUESTION_REPORT_STATUSES,
  putQuestionReportStatusResponseSchema,
  questionReportSchema,
} from 'src/routes/questionReport';

// Two identities: verifyIdToken backs the admin-only POST /api/question
// that seeds the fixture questions, verifyIdTokenUid backs
// /api/question-report's own requireUser gate.
vi.mock('src/lib/firebaseAdmin', () => ({ verifyIdToken: vi.fn(), verifyIdTokenUid: vi.fn() }));
import { verifyIdToken, verifyIdTokenUid } from 'src/lib/firebaseAdmin';

vi.mock('src/lib/facebookEventBridge', () => ({ enableFacebookEventBridge: vi.fn() }));

type QuestionDto = { id: number };

const postReport = (body: unknown) =>
  app.request('/api/question-report', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });

const getReview = (query = '') => app.request(`/api/question-report/review${query}`);

const putReviewStatus = (id: number, status: string) =>
  app.request(`/api/question-report/review/${id}/status`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ status }),
  });

const postQuestions = (body: unknown) =>
  app.request('/api/question', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });

const clearTables = async () => {
  const db = getDb();
  await db.delete(questionReportTable);
  await db.delete(pendingReplyTable);
  await db.delete(userWrongQuestionTable);
  await db.delete(replyTable);
  await db.delete(userConceptStatTable);
  await db.delete(userStatHistoryTable);
  await db.delete(questionConceptTable);
  await db.delete(questionExamTable);
  await db.update(questionTable).set({ parentId: null });
  await db.delete(questionTable);
  await db.delete(conceptTable);
  await db.delete(conceptGroupTable);
  await db.delete(examSubjectTable);
  await db.delete(examTable);
  await db.delete(subjectCategoryTable);
  await db.delete(subjectTable);
  await db.delete(categoryTable);
  await db.delete(userTable);
};

const seedFixture = async () => {
  const db = getDb();
  const [{ insertId: subjectId }] = await db
    .insert(subjectTable)
    .values({ name: 'fixture subject', createdAt: new Date() });
  const [{ insertId: examId }] = await db
    .insert(examTable)
    .values({ name: 'fixture exam', createdAt: new Date() });
  await db.insert(examSubjectTable).values({ examId, subjectId });
  // POST /api/question requires at least one concept per question, so the
  // fixture has to carry one even though nothing here reads it.
  const [{ insertId: conceptGroupId }] = await db
    .insert(conceptGroupTable)
    .values({ name: 'fixture group', subjectId, createdAt: new Date() });
  const [{ insertId: conceptId }] = await db
    .insert(conceptTable)
    .values({ name: 'fixture concept', conceptGroupId, createdAt: new Date() });
  return { subjectId, examId, conceptId };
};

const seedUser = async (firebaseUid = 'fixture-uid') => {
  const db = getDb();
  const [{ insertId: userId }] = await db.insert(userTable).values({
    firebaseUid,
    email: `${firebaseUid}@example.com`,
    name: 'fixture user',
    createdAt: new Date(),
    updatedAt: new Date(),
  });
  return userId;
};

const createQuestion = async (subjectId: number, examId: number, conceptId: number) => {
  const res = await postQuestions({
    subjectId,
    examId,
    questions: [
      {
        type: 'SINGLE',
        content: 'question content',
        options: 'A|B',
        answer: 'A',
        difficulty: 5,
        conceptIds: [conceptId],
      },
    ],
  });
  const body = (await res.json()) as QuestionDto[][];
  return body[0][0];
};

/** A GROUP with two children, which is the only way parentId gets set. */
const createGroupQuestion = async (subjectId: number, examId: number, conceptId: number) => {
  await postQuestions({
    subjectId,
    examId,
    questions: [
      {
        type: 'GROUP',
        content: '<p>passage</p>',
        difficulty: 5,
        conceptIds: [conceptId],
        childQuestions: [
          { type: 'SINGLE', sortOrder: 0, content: 'c1', options: 'A|B', answer: 'A', difficulty: 5 },
          { type: 'SINGLE', sortOrder: 1, content: 'c2', options: 'A|B', answer: 'A', difficulty: 5 },
        ],
      },
    ],
  });
  const rows = await getDb().select().from(questionTable);
  const parent = rows.find((r) => r.parentId === null)!;
  const children = rows.filter((r) => r.parentId !== null);
  return { parent, children };
};

describe('questionReport routes', () => {
  beforeAll(clearTables);

  beforeEach(() => {
    vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
  });

  afterEach(clearTables);

  afterAll(async () => {
    await closeDb();
  });

  describe('POST /', () => {
    it('rejects with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdTokenUid).mockResolvedValue(null);
      const res = await postReport({ questionId: 1, kind: 'ANSWER' });
      expect(res.status).toBe(401);
    });

    // The prefix is `question-report`, not `question/report`, so that
    // `/api/question/*`'s adminAuth never reaches it. adminAuth gates
    // exactly the mutating methods, so if the prefixes ever collide this
    // POST starts demanding an admin token and this case is what says so.
    it('accepts an ordinary signed-in user, not only an admin', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);

      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      vi.mocked(verifyIdToken).mockResolvedValue(null);
      const res = await postReport({ questionId: question.id, kind: 'CONTENT', detail: '選項重複' });
      expect(res.status).toBe(201);
    });

    it('files a report and answers with exactly the documented shape', async () => {
      const userId = await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);

      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const res = await postReport({ questionId: question.id, kind: 'ANSWER', detail: '答案應該是 B' });
      expect(res.status).toBe(201);

      const body: unknown = await res.json();
      expect(questionReportSchema.safeParse(body).error?.issues ?? []).toEqual([]);
      // zod strips what it does not know rather than rejecting it, so the
      // key set is asserted separately -- otherwise a field added to the
      // insert and spread into the response would reach clients without
      // appearing in the document.
      expect(Object.keys(body as object).sort()).toEqual([
        'createdAt',
        'detail',
        'id',
        'kind',
        'questionId',
        'status',
      ]);

      const [row] = await getDb()
        .select()
        .from(questionReportTable)
        .where(eq(questionReportTable.userId, userId));
      expect(row.questionId).toBe(question.id);
      expect(row.kind).toBe('ANSWER');
      expect(row.detail).toBe('答案應該是 B');
      expect(row.status).toBe('open');
      expect(row.handledAt).toBeNull();
      // Both are server-derived from the question row. A standalone
      // question has no parent.
      expect(row.parentId).toBeNull();
      expect(row.subjectId).toBe(subjectId);
    });

    it('stores a sub-question report against the child, with the parent recorded', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const { parent, children } = await createGroupQuestion(subjectId, examId, conceptId);

      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const res = await postReport({ questionId: children[0].id, kind: 'EXPLANATION' });
      expect(res.status).toBe(201);

      const [row] = await getDb().select().from(questionReportTable);
      expect(row.questionId).toBe(children[0].id);
      expect(row.parentId).toBe(parent.id);
      expect(row.detail).toBeNull();
    });

    // parentId and subjectId are not in the request schema at all, so a
    // client cannot file a report against a subject the question does not
    // belong to. zod strips them; this pins that they are ignored rather
    // than honoured.
    it('ignores a client-supplied parentId and subjectId', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);

      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const res = await postReport({
        questionId: question.id,
        kind: 'DISPLAY',
        parentId: 99999,
        subjectId: 99999,
      });
      expect(res.status).toBe(201);

      const [row] = await getDb().select().from(questionReportTable);
      expect(row.parentId).toBeNull();
      expect(row.subjectId).toBe(subjectId);
    });

    it('rejects an unknown question with 404', async () => {
      await seedUser();
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const res = await postReport({ questionId: 999999, kind: 'ANSWER' });
      expect(res.status).toBe(404);
    });

    it('rejects kind OTHER with no detail, and accepts it with one', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      const without = await postReport({ questionId: question.id, kind: 'OTHER' });
      expect(without.status).toBe(400);

      const withDetail = await postReport({
        questionId: question.id,
        kind: 'OTHER',
        detail: '圖片載不出來',
      });
      expect(withDetail.status).toBe(201);
    });

    it('rejects an unknown kind with 400', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const res = await postReport({ questionId: question.id, kind: 'WHATEVER' });
      expect(res.status).toBe(400);
    });

    // The catalogue of kinds lives in two places by design -- this list
    // and the DDL's comment -- so it is pinned here rather than left to
    // drift silently.
    it('accepts every kind it documents', async () => {
      expect([...QUESTION_REPORT_KINDS]).toEqual([
        'ANSWER',
        'CONTENT',
        'EXPLANATION',
        'DISPLAY',
        'OTHER',
      ]);
    });

    it('refuses a second open report on the same question by the same user', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      expect((await postReport({ questionId: question.id, kind: 'ANSWER' })).status).toBe(201);
      const again = await postReport({ questionId: question.id, kind: 'CONTENT' });
      expect(again.status).toBe(400);
      expect(((await again.json()) as { code?: string }).code).toBe('ALREADY_REPORTED');
    });

    // Not UNIQUE(user_id, question_id): once a report is closed the user
    // may find a different defect in the same question, and refusing that
    // forever would be refusing a true report. The generated column is
    // what makes both halves of this true at once.
    it('allows a new report once the previous one is closed', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');

      await postReport({ questionId: question.id, kind: 'ANSWER' });
      await getDb()
        .update(questionReportTable)
        .set({ status: 'resolved', handledAt: new Date() })
        .where(eq(questionReportTable.questionId, question.id));

      expect((await postReport({ questionId: question.id, kind: 'CONTENT' })).status).toBe(201);
      expect(await getDb().select().from(questionReportTable)).toHaveLength(2);
    });

    it("does not count another user's open report against this one", async () => {
      await seedUser('fixture-uid');
      await seedUser('other-uid');
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);

      vi.mocked(verifyIdTokenUid).mockResolvedValue('other-uid');
      expect((await postReport({ questionId: question.id, kind: 'ANSWER' })).status).toBe(201);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      expect((await postReport({ questionId: question.id, kind: 'ANSWER' })).status).toBe(201);
    });

    // The cap counts a user's open rows, and the generated UNIQUE column
    // allows only one open row per question -- so filling the allowance
    // genuinely needs MAX distinct questions. They are inserted directly
    // rather than through the admin endpoint: all the cap needs is that
    // the foreign key resolves, and twenty round trips through question
    // creation would be a slower test of the same arithmetic.
    it('caps how many reports one user may leave open', async () => {
      const userId = await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const spare = await createQuestion(subjectId, examId, conceptId);
      const db = getDb();
      const now = new Date();

      await db.insert(questionTable).values(
        Array.from({ length: MAX_OPEN_REPORTS_PER_USER }, (_, i) => ({
          uuid: `cap-${i}`,
          subjectId,
          type: 'SINGLE',
          difficulty: 5,
          adjustedDifficulty: 5,
          createdAt: now,
          updatedAt: now,
        }))
      );
      const filler = (await db.select({ id: questionTable.id }).from(questionTable))
        .filter((row) => row.id !== spare.id)
        .slice(0, MAX_OPEN_REPORTS_PER_USER);
      expect(filler).toHaveLength(MAX_OPEN_REPORTS_PER_USER);

      await db.insert(questionReportTable).values(
        filler.map((q) => ({
          userId,
          questionId: q.id,
          subjectId,
          kind: 'ANSWER',
          status: 'open',
          createdAt: now,
          updatedAt: now,
        }))
      );

      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const res = await postReport({ questionId: spare.id, kind: 'CONTENT' });
      expect(res.status).toBe(429);
      expect(((await res.json()) as { code?: string }).code).toBe('TOO_MANY_OPEN_REPORTS');

      // Closing one frees the allowance, so a prolific reporter is never
      // permanently blocked.
      await db
        .update(questionReportTable)
        .set({ status: 'resolved', handledAt: now })
        .where(eq(questionReportTable.questionId, filler[0].id));
      expect((await postReport({ questionId: spare.id, kind: 'CONTENT' })).status).toBe(201);
    });
  });

  describe('GET /review', () => {
    // 403, not 401: requireAdmin separates "no identity" from "an
    // identity that is not on the allowlist", and a client that got 401
    // here would send the user off to sign in again and back to the same
    // refusal.
    it('rejects a signed-in non-admin with 403, and no identity with 401', async () => {
      await seedUser();
      vi.mocked(verifyIdToken).mockResolvedValue('nobody@example.com');
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      expect((await getReview()).status).toBe(403);

      vi.mocked(verifyIdToken).mockResolvedValue(null);
      expect((await getReview()).status).toBe(401);
    });

    // The mount puts requireUser on the exact `/api/question-report` path
    // rather than on the wildcard, precisely so this works: ADMIN_EMAILS
    // is a token allowlist and carries no `user` row. Note there is no
    // seedUser() for the admin here, and verifyIdTokenUid answers null.
    it('reviews as an admin that has no user row at all', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      vi.mocked(verifyIdTokenUid).mockResolvedValue(null);
      const res = await getReview();
      expect(res.status).toBe(200);
    });

    it('lists open reports with the reporter, the subject and the question', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      await postReport({ questionId: question.id, kind: 'ANSWER', detail: '答案應該是 B' });

      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      const res = await getReview();
      expect(res.status).toBe(200);
      const body: unknown = await res.json();
      expect(getQuestionReportReviewResponseSchema.safeParse(body).error?.issues ?? []).toEqual([]);

      const parsed = body as {
        data: {
          id: number;
          kind: string;
          detail: string | null;
          status: string;
          handledAt: string | null;
          reporter: { email: string | null };
          subject: { name: string };
          question: { id: number; answer: string | null } | null;
          parentQuestion: unknown;
        }[];
        paginate: { total: number };
        openTotal: number;
      };
      expect(parsed.paginate.total).toBe(1);
      expect(parsed.openTotal).toBe(1);
      const [row] = parsed.data;
      expect(Object.keys(row).sort()).toEqual([
        'createdAt',
        'detail',
        'handledAt',
        'id',
        'kind',
        'parentQuestion',
        'question',
        'reporter',
        'status',
        'subject',
      ]);
      expect(row.kind).toBe('ANSWER');
      expect(row.detail).toBe('答案應該是 B');
      expect(row.status).toBe('open');
      expect(row.handledAt).toBeNull();
      expect(row.reporter.email).toBe('fixture-uid@example.com');
      expect(row.subject.name).toBe('fixture subject');
      // The reviewer is checking the key, so it has to be in the row.
      expect(row.question?.id).toBe(question.id);
      expect(row.question?.answer).toBe('A');
      expect(row.parentQuestion).toBeNull();
    });

    it('carries the 題組 passage for a sub-question report', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const { parent, children } = await createGroupQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      await postReport({ questionId: children[0].id, kind: 'CONTENT' });

      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      const body = (await (await getReview()).json()) as {
        data: { question: { id: number } | null; parentQuestion: { id: number } | null }[];
      };
      expect(body.data[0].question?.id).toBe(children[0].id);
      expect(body.data[0].parentQuestion?.id).toBe(parent.id);
    });

    it('filters by status, and keeps the open count visible while doing it', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const a = await createQuestion(subjectId, examId, conceptId);
      const b = await createQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      await postReport({ questionId: a.id, kind: 'ANSWER' });
      await postReport({ questionId: b.id, kind: 'DISPLAY' });

      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      const open = (await (await getReview()).json()) as { data: { id: number }[] };
      await putReviewStatus(open.data[0].id, 'resolved');

      const stillOpen = (await (await getReview()).json()) as {
        data: unknown[];
        openTotal: number;
      };
      expect(stillOpen.data).toHaveLength(1);

      const resolved = (await (await getReview('?status=resolved')).json()) as {
        data: unknown[];
        paginate: { total: number };
        openTotal: number;
      };
      expect(resolved.data).toHaveLength(1);
      expect(resolved.paginate.total).toBe(1);
      // The point of openTotal: the queue size does not disappear while
      // the resolved list is on screen.
      expect(resolved.openTotal).toBe(1);

      const all = (await (await getReview('?status=all')).json()) as { paginate: { total: number } };
      expect(all.paginate.total).toBe(2);
    });

    it('rejects an unknown status filter with 400', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      expect((await getReview('?status=pending')).status).toBe(400);
    });
  });

  describe('PUT /review/:id/status', () => {
    it('rejects a signed-in non-admin with 403, and no identity with 401', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue('nobody@example.com');
      expect((await putReviewStatus(1, 'resolved')).status).toBe(403);
      vi.mocked(verifyIdToken).mockResolvedValue(null);
      expect((await putReviewStatus(1, 'resolved')).status).toBe(401);
    });

    it('rejects an unknown report with 404', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      expect((await putReviewStatus(999999, 'resolved')).status).toBe(404);
    });

    it('rejects a status it does not define with 400', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      expect([...QUESTION_REPORT_STATUSES]).toEqual(['open', 'resolved', 'rejected']);
      expect((await putReviewStatus(1, 'done')).status).toBe(400);
    });

    it('closes a report, stamps handledAt, and clears it again on reopen', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const created = (await (
        await postReport({ questionId: question.id, kind: 'EXPLANATION' })
      ).json()) as { id: number };

      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      const res = await putReviewStatus(created.id, 'rejected');
      expect(res.status).toBe(200);
      const saved: unknown = await res.json();
      expect(putQuestionReportStatusResponseSchema.safeParse(saved).error?.issues ?? []).toEqual([]);
      expect(Object.keys(saved as object).sort()).toEqual(['handledAt', 'id', 'status']);
      expect((saved as { handledAt: string | null }).handledAt).toEqual(expect.any(String));

      const [rejected] = await getDb()
        .select()
        .from(questionReportTable)
        .where(eq(questionReportTable.id, created.id));
      expect(rejected.status).toBe('rejected');
      expect(rejected.handledAt).not.toBeNull();

      // Reopening clears the stamp, so the column never claims a closed
      // report that is sitting in the queue.
      const reopened = await putReviewStatus(created.id, 'open');
      expect(reopened.status).toBe(200);
      expect(((await reopened.json()) as { handledAt: string | null }).handledAt).toBeNull();
      const [back] = await getDb()
        .select()
        .from(questionReportTable)
        .where(eq(questionReportTable.id, created.id));
      expect(back.status).toBe('open');
      expect(back.handledAt).toBeNull();
    });

    // Closing a report frees the user to file another one on the same
    // question -- so reopening the first can collide with it. The
    // generated UNIQUE column is what refuses that, and the route lets it:
    // a 500 here is the honest answer to "make two open reports for one
    // pair", which is exactly what the index exists to prevent.
    it('cannot reopen a report when a newer open one exists for the same pair', async () => {
      await seedUser();
      const { subjectId, examId, conceptId } = await seedFixture();
      const question = await createQuestion(subjectId, examId, conceptId);
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      const first = (await (
        await postReport({ questionId: question.id, kind: 'ANSWER' })
      ).json()) as { id: number };

      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      await putReviewStatus(first.id, 'resolved');
      vi.mocked(verifyIdTokenUid).mockResolvedValue('fixture-uid');
      expect((await postReport({ questionId: question.id, kind: 'CONTENT' })).status).toBe(201);

      vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
      const res = await putReviewStatus(first.id, 'open');
      expect(res.status).toBeGreaterThanOrEqual(400);
      const [still] = await getDb()
        .select()
        .from(questionReportTable)
        .where(eq(questionReportTable.id, first.id));
      expect(still.status).toBe('resolved');
    });
  });
});
