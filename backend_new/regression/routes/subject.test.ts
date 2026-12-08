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
import { randomUUID } from 'node:crypto';
import { app } from 'src/app';
import { closeDb, getDb } from 'src/db/client';
import {
  categoryTable,
  conceptGroupTable,
  conceptTable,
  examSubjectTable,
  examTable,
  questionTable,
  subjectCategoryTable,
  subjectTable,
  tagTable,
} from 'src/db/schema';
import { ADMIN_EMAILS } from 'src/middleware/adminAuth';
import {
  getSubjectByIdResponseSchema,
  getSubjectListResponseSchema,
  getSubjectPracticeResponseSchema,
  subjectCategoryResponseSchema,
  subjectSchema,
} from 'src/routes/subject';

// The admin gate is exercised end-to-end in its own describe block below;
// every other test just needs writes to succeed, so default the mocked
// Firebase verification to the admin identity.
vi.mock('src/lib/firebaseAdmin', () => ({ verifyIdToken: vi.fn() }));
import { verifyIdToken } from 'src/lib/firebaseAdmin';

type SubjectDto = {
  id: number;
  name: string;
  sortOrder: number;
  createdAt: string;
};

const postSubject = (body: unknown) =>
  app.request('/api/subject', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });

const putSubject = (id: number | string, body: unknown) =>
  app.request(`/api/subject/${id}`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });

const deleteSubject = (id: number | string) =>
  app.request(`/api/subject/${id}`, { method: 'DELETE' });

const getSubjectCategory = (id: number | string) =>
  app.request(`/api/subject/${id}/category`);

const putSubjectCategory = (id: number | string, body: unknown) =>
  app.request(`/api/subject/${id}/category`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });

// Cleared in FK-safe order: subject_category, exam_subject, tag, concept,
// and concept_group all reference subject (concept via concept_group), so
// they must go first.
// Written straight into the table rather than through POST
// /api/question: that route wants an exam and a concept this file's
// subjects need not have, and GET /:id/practice reads only subject_id,
// parent_id, enabled and type.
const seedQuestion = async (
  subjectId: number,
  type: string,
  options: { enabled?: boolean; parentId?: number } = {}
) => {
  const [{ insertId }] = await getDb()
    .insert(questionTable)
    .values({
      uuid: randomUUID(),
      subjectId,
      type,
      parentId: options.parentId ?? null,
      enabled: options.enabled ?? true,
      difficulty: 5,
      adjustedDifficulty: 5,
      createdAt: new Date(),
    });
  return insertId;
};

const getPractice = (id: number | string) => app.request(`/api/subject/${id}/practice`);

const clearTables = async () => {
  const db = getDb();
  // question references subject, and itself through parentId -- a bulk
  // DELETE can reach a parent before a child still pointing at it, so
  // null the self-references out first. Same concern, same fix as in
  // regression/routes/question.test.ts.
  await db.update(questionTable).set({ parentId: null });
  await db.delete(questionTable);
  await db.delete(subjectCategoryTable);
  await db.delete(examSubjectTable);
  await db.delete(tagTable);
  await db.delete(conceptTable);
  await db.delete(conceptGroupTable);
  await db.delete(subjectTable);
  await db.delete(categoryTable);
  await db.delete(examTable);
};

describe('subject routes', () => {
  beforeAll(clearTables);

  beforeEach(() => {
    vi.mocked(verifyIdToken).mockResolvedValue(ADMIN_EMAILS[0]);
  });

  afterEach(clearTables);

  afterAll(async () => {
    await closeDb();
  });

  it('lists subjects, empty when there is no data', async () => {
    const res = await app.request('/api/subject');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({
      data: [],
      paginate: { total: 0, page: 1, limit: 20, totalPages: 1 },
    });
  });

  it('creates a subject with a default sortOrder and lists it back', async () => {
    const postRes = await postSubject({ name: 'algebra' });
    expect(postRes.status).toBe(201);
    const created = (await postRes.json()) as SubjectDto;
    expect(created).toMatchObject({ name: 'algebra', sortOrder: 0 });
    expect(created.id).toEqual(expect.any(Number));

    const listRes = await app.request('/api/subject');
    const listBody = (await listRes.json()) as {
      data: (SubjectDto & { categories: string | null })[];
    };
    // GET / (admin list) only selects the columns its UI needs -- not the
    // full row POST returns, so durationMedianMs (an internal stat, never
    // part of this list's DTO) is deliberately absent here.
    const { durationMedianMs: _durationMedianMs, ...createdWithoutDurationMedian } = created as SubjectDto & {
      durationMedianMs: number | null;
    };
    expect(listBody.data).toEqual([{ ...createdWithoutDurationMedian, categories: null }]);
  });

  it('shows a comma-separated list of linked category names', async () => {
    const created = (await (
      await postSubject({ name: 'chemistry' })
    ).json()) as SubjectDto;
    const db = getDb();
    const [{ insertId: examCatId }] = await db
      .insert(categoryTable)
      .values({ name: 'science', createdAt: new Date() });
    const [{ insertId: examPrepCatId }] = await db
      .insert(categoryTable)
      .values({ name: 'exam prep', createdAt: new Date() });
    await db.insert(subjectCategoryTable).values([
      { subjectId: created.id, categoryId: examCatId },
      { subjectId: created.id, categoryId: examPrepCatId },
    ]);

    const res = await app.request('/api/subject');
    const { data } = (await res.json()) as {
      data: (SubjectDto & { categories: string | null })[];
    };
    expect(data[0].categories).toBe('exam prep, science');
  });

  it('lists subjects ordered by sortOrder', async () => {
    const second = (await (
      await postSubject({ name: 'geometry', sortOrder: 2 })
    ).json()) as SubjectDto;
    const first = (await (
      await postSubject({ name: 'arithmetic', sortOrder: 1 })
    ).json()) as SubjectDto;

    const res = await app.request('/api/subject');
    const { data } = (await res.json()) as { data: SubjectDto[] };
    expect(data.map((s) => s.id)).toEqual([first.id, second.id]);
  });

  it('fetches a subject by id, bundled with its (empty) exams/tags/concept groups', async () => {
    const created = (await (
      await postSubject({ name: 'biology' })
    ).json()) as SubjectDto;

    const res = await app.request(`/api/subject/${created.id}`);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({
      ...created,
      exams: [],
      tags: [],
      conceptGroups: [],
    });
  });

  it('bundles linked exams, tags, and concept groups (with their concepts) for a subject', async () => {
    const created = (await (
      await postSubject({ name: 'anatomy' })
    ).json()) as SubjectDto;
    const db = getDb();
    const [{ insertId: examId }] = await db
      .insert(examTable)
      .values({ name: 'midterm', createdAt: new Date() });
    await db
      .insert(examSubjectTable)
      .values({ examId, subjectId: created.id });
    const [{ insertId: tagId }] = await db
      .insert(tagTable)
      .values({ name: 'important', subjectId: created.id, createdAt: new Date() });
    const [{ insertId: groupId }] = await db
      .insert(conceptGroupTable)
      .values({ name: 'cells', subjectId: created.id, createdAt: new Date() });
    const [{ insertId: conceptId }] = await db
      .insert(conceptTable)
      .values({ name: 'mitochondria', conceptGroupId: groupId, createdAt: new Date() });

    const res = await app.request(`/api/subject/${created.id}`);
    expect(await res.json()).toEqual({
      ...created,
      exams: [{ id: examId, name: 'midterm' }],
      tags: [{ id: tagId, name: 'important' }],
      conceptGroups: [
        { id: groupId, name: 'cells', concepts: [{ id: conceptId, name: 'mitochondria' }] },
      ],
    });
  });

  it('includes a concept group with no concepts yet as an empty concepts array', async () => {
    const created = (await (
      await postSubject({ name: 'empty group subject' })
    ).json()) as SubjectDto;
    const db = getDb();
    const [{ insertId: groupId }] = await db
      .insert(conceptGroupTable)
      .values({ name: 'no concepts yet', subjectId: created.id, createdAt: new Date() });

    const res = await app.request(`/api/subject/${created.id}`);
    const body = (await res.json()) as { conceptGroups: unknown };
    expect(body.conceptGroups).toEqual([
      { id: groupId, name: 'no concepts yet', concepts: [] },
    ]);
  });

  it('404s for an unknown subject id', async () => {
    const res = await app.request('/api/subject/999999');
    expect(res.status).toBe(404);
    expect(await res.json()).toMatchObject({
      status: 404,
      name: 'NotFoundError',
      code: 'NOT_FOUND',
    });
  });

  it('rejects a missing name with 400 before touching the database', async () => {
    const res = await postSubject({});
    expect(res.status).toBe(400);
  });

  describe('PUT /:id', () => {
    it('updates a subject and returns the updated record', async () => {
      const created = (await (
        await postSubject({ name: 'old name', sortOrder: 1 })
      ).json()) as SubjectDto;

      const res = await putSubject(created.id, {
        name: 'new name',
        sortOrder: 5,
      });
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({
        ...created,
        name: 'new name',
        sortOrder: 5,
      });

      const getRes = await app.request(`/api/subject/${created.id}`);
      expect(await getRes.json()).toMatchObject({
        name: 'new name',
        sortOrder: 5,
      });
    });

    it('404s for an unknown subject id', async () => {
      const res = await putSubject(999999, { name: 'anything' });
      expect(res.status).toBe(404);
      expect(await res.json()).toMatchObject({
        status: 404,
        name: 'NotFoundError',
        code: 'NOT_FOUND',
      });
    });

    it('rejects a missing name with 400 before touching the database', async () => {
      const created = (await (
        await postSubject({ name: 'keep me' })
      ).json()) as SubjectDto;

      const res = await putSubject(created.id, {});
      expect(res.status).toBe(400);

      const getRes = await app.request(`/api/subject/${created.id}`);
      expect(await getRes.json()).toMatchObject({ name: 'keep me' });
    });
  });

  describe('DELETE /:id', () => {
    it('deletes a subject', async () => {
      const created = (await (
        await postSubject({ name: 'to delete' })
      ).json()) as SubjectDto;

      const res = await deleteSubject(created.id);
      expect(res.status).toBe(204);

      const getRes = await app.request(`/api/subject/${created.id}`);
      expect(getRes.status).toBe(404);
    });

    it('404s for an unknown subject id', async () => {
      const res = await deleteSubject(999999);
      expect(res.status).toBe(404);
      expect(await res.json()).toMatchObject({
        status: 404,
        name: 'NotFoundError',
        code: 'NOT_FOUND',
      });
    });

    it('deletes a subject that still has linked categories', async () => {
      const created = (await (
        await postSubject({ name: 'linked' })
      ).json()) as SubjectDto;
      const db = getDb();
      const [{ insertId: catId }] = await db
        .insert(categoryTable)
        .values({ name: 'linked category', createdAt: new Date() });
      await db
        .insert(subjectCategoryTable)
        .values({ subjectId: created.id, categoryId: catId });

      const res = await deleteSubject(created.id);
      expect(res.status).toBe(204);
    });

    it('deletes a subject that still has linked exams', async () => {
      const created = (await (
        await postSubject({ name: 'exam-linked' })
      ).json()) as SubjectDto;
      const db = getDb();
      const [{ insertId: examId }] = await db
        .insert(examTable)
        .values({ name: 'linked exam', createdAt: new Date() });
      await db
        .insert(examSubjectTable)
        .values({ examId, subjectId: created.id });

      const res = await deleteSubject(created.id);
      expect(res.status).toBe(204);
    });
  });

  describe('/:id/category', () => {
    it('returns an empty array for a subject with no linked categories', async () => {
      const created = (await (
        await postSubject({ name: 'no links' })
      ).json()) as SubjectDto;

      const res = await getSubjectCategory(created.id);
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ categoryIds: [] });
    });

    it('404s GET for an unknown subject id', async () => {
      const res = await getSubjectCategory(999999);
      expect(res.status).toBe(404);
    });

    it('sets, replaces, and clears category links', async () => {
      const subject = (await (
        await postSubject({ name: 'physics' })
      ).json()) as SubjectDto;
      const db = getDb();
      const [{ insertId: cat1 }] = await db
        .insert(categoryTable)
        .values({ name: 'science', createdAt: new Date() });
      const [{ insertId: cat2 }] = await db
        .insert(categoryTable)
        .values({ name: 'exam prep', createdAt: new Date() });

      const setRes = await putSubjectCategory(subject.id, {
        categoryIds: [cat1, cat2],
      });
      expect(setRes.status).toBe(200);
      const setBody = (await setRes.json()) as { categoryIds: number[] };
      expect(setBody.categoryIds.sort()).toEqual([cat1, cat2].sort());

      const getRes = await getSubjectCategory(subject.id);
      const getBody = (await getRes.json()) as { categoryIds: number[] };
      expect(getBody.categoryIds.sort()).toEqual([cat1, cat2].sort());

      // Replacing with a single id should drop the other link, not add to it.
      const replaceRes = await putSubjectCategory(subject.id, {
        categoryIds: [cat1],
      });
      expect(await replaceRes.json()).toEqual({ categoryIds: [cat1] });

      // An empty array clears all links.
      const clearRes = await putSubjectCategory(subject.id, {
        categoryIds: [],
      });
      expect(await clearRes.json()).toEqual({ categoryIds: [] });
    });

    it('404s PUT for an unknown subject id', async () => {
      const res = await putSubjectCategory(999999, { categoryIds: [] });
      expect(res.status).toBe(404);
    });

    it('rejects a non-array categoryIds with 400', async () => {
      const subject = (await (
        await postSubject({ name: 'invalid body' })
      ).json()) as SubjectDto;

      const res = await putSubjectCategory(subject.id, { categoryIds: 1 });
      expect(res.status).toBe(400);
    });
  });

  describe('pagination and sorting', () => {
    it('paginates with limit/offset and reports page metadata', async () => {
      await postSubject({ name: 'c-charlie' });
      await postSubject({ name: 'a-alpha' });
      await postSubject({ name: 'b-bravo' });

      const res = await app.request('/api/subject?limit=2&offset=0&sort=name');
      const body = (await res.json()) as {
        data: SubjectDto[];
        paginate: { total: number; page: number; limit: number; totalPages: number };
      };
      expect(body.data).toHaveLength(2);
      expect(body.paginate).toEqual({
        total: 3,
        page: 1,
        limit: 2,
        totalPages: 2,
      });

      const page2 = await app.request(
        '/api/subject?limit=2&offset=2&sort=name'
      );
      const page2Body = (await page2.json()) as { data: SubjectDto[] };
      expect(page2Body.data).toHaveLength(1);
    });

    it('sorts by name ascending and descending', async () => {
      await postSubject({ name: 'c-charlie' });
      await postSubject({ name: 'a-alpha' });
      await postSubject({ name: 'b-bravo' });

      const ascRes = await app.request('/api/subject?sort=name&order=asc');
      const ascBody = (await ascRes.json()) as { data: SubjectDto[] };
      expect(ascBody.data.map((s) => s.name)).toEqual([
        'a-alpha',
        'b-bravo',
        'c-charlie',
      ]);

      const descRes = await app.request('/api/subject?sort=name&order=desc');
      const descBody = (await descRes.json()) as { data: SubjectDto[] };
      expect(descBody.data.map((s) => s.name)).toEqual([
        'c-charlie',
        'b-bravo',
        'a-alpha',
      ]);
    });

    it('rejects an out-of-range limit with 400', async () => {
      const res = await app.request('/api/subject?limit=99999');
      expect(res.status).toBe(400);
    });

    it('rejects an invalid sort column with 400', async () => {
      const res = await app.request('/api/subject?sort=bogus');
      expect(res.status).toBe(400);
    });
  });

  /**
   * What the OpenAPI document promises, against what is sent.
   *
   * The key checks carry the weight here, and not only because zod
   * strips unknown keys rather than rejecting them: `subject` also has a
   * `duration_median_ms` column, an internal statistic the points
   * time-weight reads, and every one of these handlers used to return it
   * because it returned the row. These assertions are what keep it out
   * of a response described nowhere.
   */
  describe('/:id/practice', () => {
    it("carries the subject's filter lists, its servable types and its count", async () => {
      const created = (await (await postSubject({ name: 'practice bundle' })).json()) as SubjectDto;
      const db = getDb();
      const [{ insertId: examId }] = await db
        .insert(examTable)
        .values({ name: 'practice exam', createdAt: new Date() });
      await db.insert(examSubjectTable).values({ examId, subjectId: created.id });
      const [{ insertId: tagId }] = await db
        .insert(tagTable)
        .values({ name: 'practice tag', subjectId: created.id, createdAt: new Date() });
      const [{ insertId: groupId }] = await db
        .insert(conceptGroupTable)
        .values({ name: 'practice group', subjectId: created.id, createdAt: new Date() });
      const [{ insertId: conceptId }] = await db
        .insert(conceptTable)
        .values({ name: 'practice concept', conceptGroupId: groupId, createdAt: new Date() });
      await seedQuestion(created.id, 'SINGLE');
      await seedQuestion(created.id, 'SINGLE');
      await seedQuestion(created.id, 'TRUE_FALSE');

      const res = await getPractice(created.id);
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({
        exams: [{ id: examId, name: 'practice exam' }],
        tags: [{ id: tagId, name: 'practice tag' }],
        conceptGroups: [
          {
            id: groupId,
            name: 'practice group',
            concepts: [{ id: conceptId, name: 'practice concept' }],
          },
        ],
        questionTypes: ['SINGLE', 'TRUE_FALSE'],
        questionCount: 3,
      });
    });

    // The three lists are the same query GET /:id answers with, so the
    // practice page's exam/tag/concept filters and the admin "add
    // questions" flow cannot drift apart.
    it('reports the same three lists as GET /:id', async () => {
      const created = (await (await postSubject({ name: 'same lists' })).json()) as SubjectDto;
      const db = getDb();
      const [{ insertId: examId }] = await db
        .insert(examTable)
        .values({ name: 'shared exam', createdAt: new Date() });
      await db.insert(examSubjectTable).values({ examId, subjectId: created.id });
      await db
        .insert(tagTable)
        .values({ name: 'shared tag', subjectId: created.id, createdAt: new Date() });
      const [{ insertId: groupId }] = await db
        .insert(conceptGroupTable)
        .values({ name: 'shared group', subjectId: created.id, createdAt: new Date() });
      await db
        .insert(conceptTable)
        .values({ name: 'shared concept', conceptGroupId: groupId, createdAt: new Date() });

      const detail = (await (await app.request(`/api/subject/${created.id}`)).json()) as object;
      const practice = (await (await getPractice(created.id)).json()) as Record<string, unknown>;
      expect({
        exams: practice.exams,
        tags: practice.tags,
        conceptGroups: practice.conceptGroups,
      }).toEqual({
        exams: (detail as Record<string, unknown>).exams,
        tags: (detail as Record<string, unknown>).tags,
        conceptGroups: (detail as Record<string, unknown>).conceptGroups,
      });
    });

    it('is empty lists, no types and 0 for a subject with nothing on it', async () => {
      const created = (await (await postSubject({ name: 'bare subject' })).json()) as SubjectDto;

      const res = await getPractice(created.id);
      expect(await res.json()).toEqual({
        exams: [],
        tags: [],
        conceptGroups: [],
        questionTypes: [],
        questionCount: 0,
      });
    });

    it('orders the types canonically, not by when the rows were written', async () => {
      const created = (await (await postSubject({ name: 'type order' })).json()) as SubjectDto;
      await seedQuestion(created.id, 'TRUE_FALSE');
      await seedQuestion(created.id, 'CLOZE');
      await seedQuestion(created.id, 'MULTIPLE');
      await seedQuestion(created.id, 'SINGLE');

      const body = (await (await getPractice(created.id)).json()) as { questionTypes: string[] };
      expect(body.questionTypes).toEqual(['SINGLE', 'MULTIPLE', 'TRUE_FALSE', 'CLOZE']);
    });

    // Both numbers sit behind the same gate GET /api/question/count uses,
    // so the filter cannot offer an option that reports 0 available.
    it('leaves out a type only a disabled question has, and does not count it', async () => {
      const created = (await (await postSubject({ name: 'disabled type' })).json()) as SubjectDto;
      await seedQuestion(created.id, 'SINGLE');
      await seedQuestion(created.id, 'MULTIPLE', { enabled: false });

      const res = await getPractice(created.id);
      expect(await res.json()).toMatchObject({ questionTypes: ['SINGLE'], questionCount: 1 });
    });

    it("names a 題組 as GROUP and counts it once, not by its children", async () => {
      const created = (await (await postSubject({ name: 'group subject' })).json()) as SubjectDto;
      const groupId = await seedQuestion(created.id, 'GROUP');
      await seedQuestion(created.id, 'SINGLE', { parentId: groupId });
      await seedQuestion(created.id, 'SINGLE', { parentId: groupId });

      const res = await getPractice(created.id);
      expect(await res.json()).toMatchObject({ questionTypes: ['GROUP'], questionCount: 1 });
    });

    // question.type is a varchar older than the six-value validation, so
    // a row can hold something GET /api/question/count would reject as a
    // types filter. It is still a servable question, so it is still
    // counted -- it just is not offered as an option that 400s on click.
    it('drops a type outside the six from the options while still counting the row', async () => {
      const created = (await (await postSubject({ name: 'legacy type' })).json()) as SubjectDto;
      await seedQuestion(created.id, 'SINGLE');
      await seedQuestion(created.id, 'ESSAY');

      const res = await getPractice(created.id);
      expect(await res.json()).toMatchObject({ questionTypes: ['SINGLE'], questionCount: 2 });
    });

    it("ignores another subject's questions", async () => {
      const mine = (await (await postSubject({ name: 'mine' })).json()) as SubjectDto;
      const other = (await (await postSubject({ name: 'other' })).json()) as SubjectDto;
      await seedQuestion(mine.id, 'SINGLE');
      await seedQuestion(other.id, 'MULTIPLE');
      await seedQuestion(other.id, 'MULTIPLE');

      const res = await getPractice(mine.id);
      expect(await res.json()).toMatchObject({ questionTypes: ['SINGLE'], questionCount: 1 });
    });

    it('404s for an unknown subject id rather than reporting an empty one', async () => {
      const res = await getPractice(999999);
      expect(res.status).toBe(404);
      expect(await res.json()).toMatchObject({ status: 404, name: 'NotFoundError' });
    });

    it('leaves the read ungated even with no valid identity', async () => {
      const created = (await (await postSubject({ name: 'ungated practice' })).json()) as SubjectDto;
      vi.mocked(verifyIdToken).mockResolvedValue(null);
      const res = await getPractice(created.id);
      expect(res.status).toBe(200);
    });
  });

  describe('the OpenAPI document', () => {
    it('describes exactly what the list and the writes send', async () => {
      const created = (await (
        await postSubject({ name: 'documented', sortOrder: 3 })
      ).json()) as SubjectDto;

      expect(Object.keys(created).sort()).toEqual(['createdAt', 'id', 'name', 'sortOrder']);
      expect(subjectSchema.safeParse(created).error?.issues ?? []).toEqual([]);

      const updated: unknown = await (
        await putSubject(created.id, { name: 'documented still', sortOrder: 4 })
      ).json();
      expect(subjectSchema.safeParse(updated).error?.issues ?? []).toEqual([]);
      expect(Object.keys(updated as object).sort()).toEqual([
        'createdAt',
        'id',
        'name',
        'sortOrder',
      ]);

      const list: unknown = await (await app.request('/api/subject')).json();
      const listParsed = getSubjectListResponseSchema.safeParse(list);
      expect(listParsed.error?.issues ?? []).toEqual([]);
      expect(Object.keys(list as object).sort()).toEqual(['data', 'paginate']);
      // The list adds its own `categories` aggregate, and still no median.
      expect(Object.keys((list as { data: object[] }).data[0]).sort()).toEqual([
        'categories',
        'createdAt',
        'id',
        'name',
        'sortOrder',
      ]);
    });

    it('describes exactly what the single read sends, relations and all', async () => {
      const created = (await (
        await postSubject({ name: 'documented bundle' })
      ).json()) as SubjectDto;
      const db = getDb();
      const [{ insertId: examId }] = await db
        .insert(examTable)
        .values({ name: 'an exam', createdAt: new Date() });
      await db.insert(examSubjectTable).values({ examId, subjectId: created.id });
      await db
        .insert(tagTable)
        .values({ subjectId: created.id, name: 'a tag', createdAt: new Date() });
      const [{ insertId: groupId }] = await db
        .insert(conceptGroupTable)
        .values({ subjectId: created.id, name: 'a group', createdAt: new Date() });
      await db
        .insert(conceptTable)
        .values({ conceptGroupId: groupId, name: 'a concept', createdAt: new Date() });

      const body: unknown = await (await app.request(`/api/subject/${created.id}`)).json();

      const parsed = getSubjectByIdResponseSchema.safeParse(body);
      expect(parsed.error?.issues ?? []).toEqual([]);
      expect(parsed.success).toBe(true);
      expect(Object.keys(body as object).sort()).toEqual([
        'conceptGroups',
        'createdAt',
        'exams',
        'id',
        'name',
        'sortOrder',
        'tags',
      ]);

      const record = body as {
        exams: object[];
        tags: object[];
        conceptGroups: { concepts: object[] }[];
      };
      expect(Object.keys(record.exams[0]).sort()).toEqual(['id', 'name']);
      expect(Object.keys(record.tags[0]).sort()).toEqual(['id', 'name']);
      expect(Object.keys(record.conceptGroups[0]).sort()).toEqual(['concepts', 'id', 'name']);
      expect(Object.keys(record.conceptGroups[0].concepts[0]).sort()).toEqual(['id', 'name']);
    });

    it('describes exactly what the practice bundle sends', async () => {
      const created = (await (
        await postSubject({ name: 'documented practice' })
      ).json()) as SubjectDto;
      const db = getDb();
      const [{ insertId: examId }] = await db
        .insert(examTable)
        .values({ name: 'an exam', createdAt: new Date() });
      await db.insert(examSubjectTable).values({ examId, subjectId: created.id });
      await db
        .insert(tagTable)
        .values({ subjectId: created.id, name: 'a tag', createdAt: new Date() });
      const [{ insertId: groupId }] = await db
        .insert(conceptGroupTable)
        .values({ subjectId: created.id, name: 'a group', createdAt: new Date() });
      await db
        .insert(conceptTable)
        .values({ conceptGroupId: groupId, name: 'a concept', createdAt: new Date() });
      await seedQuestion(created.id, 'SINGLE');

      const body: unknown = await (await getPractice(created.id)).json();

      const parsed = getSubjectPracticeResponseSchema.safeParse(body);
      expect(parsed.error?.issues ?? []).toEqual([]);
      expect(parsed.success).toBe(true);
      // No subject fields: the page clicked the name out of a list it
      // already had, so the bundle carries only what it cannot derive.
      expect(Object.keys(body as object).sort()).toEqual([
        'conceptGroups',
        'exams',
        'questionCount',
        'questionTypes',
        'tags',
      ]);

      const record = body as {
        exams: object[];
        tags: object[];
        conceptGroups: { concepts: object[] }[];
      };
      expect(Object.keys(record.exams[0]).sort()).toEqual(['id', 'name']);
      expect(Object.keys(record.tags[0]).sort()).toEqual(['id', 'name']);
      expect(Object.keys(record.conceptGroups[0]).sort()).toEqual(['concepts', 'id', 'name']);
      expect(Object.keys(record.conceptGroups[0].concepts[0]).sort()).toEqual(['id', 'name']);
    });

    it('describes exactly what the category links send', async () => {
      const created = (await (
        await postSubject({ name: 'documented links' })
      ).json()) as SubjectDto;
      const [{ insertId: categoryId }] = await getDb()
        .insert(categoryTable)
        .values({ name: 'a category', createdAt: new Date() });

      const saved: unknown = await (
        await putSubjectCategory(created.id, { categoryIds: [categoryId] })
      ).json();
      expect(subjectCategoryResponseSchema.safeParse(saved).error?.issues ?? []).toEqual([]);
      expect(Object.keys(saved as object).sort()).toEqual(['categoryIds']);

      const read: unknown = await (await getSubjectCategory(created.id)).json();
      expect(subjectCategoryResponseSchema.safeParse(read).error?.issues ?? []).toEqual([]);
      expect(Object.keys(read as object).sort()).toEqual(['categoryIds']);
    });
  });

  describe('admin auth gate', () => {
    it('rejects a write with 401 when there is no valid identity', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue(null);

      const res = await postSubject({ name: 'blocked' });
      expect(res.status).toBe(401);
      expect(await res.json()).toMatchObject({
        status: 401,
        name: 'UnauthorizedError',
        code: 'UNAUTHORIZED',
      });
    });

    it('rejects a write with 403 for a non-admin email', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue('someone-else@example.com');

      const res = await postSubject({ name: 'blocked' });
      expect(res.status).toBe(403);
      expect(await res.json()).toMatchObject({
        status: 403,
        name: 'ForbiddenError',
        code: 'FORBIDDEN',
      });
    });

    it('gates the /:id/category relation write the same way', async () => {
      const subject = (await (
        await postSubject({ name: 'gated relation' })
      ).json()) as SubjectDto;

      vi.mocked(verifyIdToken).mockResolvedValue(null);
      const res = await putSubjectCategory(subject.id, { categoryIds: [] });
      expect(res.status).toBe(401);
    });

    it('leaves GET ungated even with no valid identity', async () => {
      vi.mocked(verifyIdToken).mockResolvedValue(null);

      const res = await app.request('/api/subject');
      expect(res.status).toBe(200);
    });
  });
});
