import 'zod-openapi/extend';
import { zValidator } from '@hono/zod-validator';
import { and, asc, count, desc, eq, exists, gt, inArray, isNull, lte, sql } from 'drizzle-orm';
import { Hono } from 'hono';
import { describeRoute, resolver } from 'hono-openapi';
import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import {
  categoryTable,
  conceptGroupTable,
  conceptTable,
  examSubjectTable,
  examTable,
  pendingReplyTable,
  questionConceptTable,
  questionExamTable,
  questionTable,
  questionTagTable,
  replyTable,
  subjectCategoryTable,
  subjectTable,
  tagTable,
  userConceptStatTable,
} from 'src/db/schema';
import { enableFacebookEventBridge } from 'src/lib/facebookEventBridge';
import { generateJsonFromImages } from 'src/lib/genai';
import { MASTERY_PRIOR } from 'src/lib/mastery';
import { uploadToS3 } from 'src/lib/s3';
import { DEFAULT_LIMIT, genPagination, MAX_LIMIT, paginationSchema } from 'src/lib/paginator';
import {
  buildQuestionExtractPrompt,
  QUESTION_EXTRACT_INSTRUCTION,
} from 'src/lib/questionPrompt';
import {
  CHILD_QUESTION_TYPE_ENUM,
  QUESTION_TYPE_ENUM,
} from 'src/lib/questionType';
import { UserEnv } from 'src/middleware/requireUser';
import { TransactionEnv } from 'src/middleware/transaction';
import { BadGatewayError, BadRequestError, NotFoundError } from 'src/model/error';

/**
 * The sentinel the extraction prompt plants where the screenshot had a
 * figure (<img src="https://img-placeholder-1">), to be swapped for a
 * real URL by a human.
 *
 * Nothing replaces it automatically, so storing one leaves a question
 * that is broken forever: the img resolves to nothing in the app, in the
 * admin preview, and -- because new questions are enabled by default --
 * in the Facebook post image, which would publish the broken figure.
 *
 * Rejected rather than stripped. Dropping the tag would lose the one
 * piece of information worth keeping, which is that a figure belongs
 * there at all; the question would then look complete while silently
 * missing its diagram.
 */
const IMAGE_PLACEHOLDER = 'img-placeholder';

const assertNoImagePlaceholder = (content: string | undefined, where: string): void => {
  if (content !== undefined && content.toLowerCase().includes(IMAGE_PLACEHOLDER))
    throw new BadRequestError(
      `${where} still contains an unreplaced image placeholder`,
      'QUESTION_IMAGE_PLACEHOLDER'
    );
};

/**
 * A CLOZE question's blank count lives in two places that have to agree:
 * the number of data-blank markers in the passage, and the length of
 * `answer` (one character per blank, in the order the blanks appear).
 *
 * Checked here because a mismatch raises no error anywhere downstream.
 * The passage would show ten blanks while the answer area lays out nine
 * rows, and every blank past the missing one would be scored against the
 * wrong position -- a question that is quietly mis-scored forever, which
 * is worse than a 400 the admin sees while the preview page is still
 * open. Same reasoning as assertNoImagePlaceholder above.
 *
 * Only the count is checked, not which numbers were used: those are the
 * original paper's (31, 32, ...) and carry no meaning here beyond being
 * the labels the frontend prints beside each row.
 */
const DATA_BLANK = /\bdata-blank\s*=\s*["']?\d{1,3}["']?/gi;

const assertClozeBlanksMatchAnswer = (
  type: string,
  content: string | undefined,
  answer: string | undefined,
  where: string
): void => {
  if (type !== 'CLOZE') return;
  const blanks = content?.match(DATA_BLANK)?.length ?? 0;
  if (blanks === 0)
    throw new BadRequestError(
      `${where} is a CLOZE question but its content has no data-blank marker`,
      'QUESTION_CLOZE_NO_BLANK'
    );
  const answerLength = answer?.length ?? 0;
  if (blanks !== answerLength)
    throw new BadRequestError(
      `${where} has ${blanks} data-blank marker(s) but an answer of length ${answerLength}`,
      'QUESTION_CLOZE_BLANK_MISMATCH'
    );
};

type Db = TransactionEnv['Variables']['db'];

/**
 * One sub-question of a 題組.
 *
 * Shared by creation and by `PUT /:id/child/:childId`, deliberately: a
 * child that can be created but not re-stated in the same shape is a form
 * the admin page cannot round-trip.
 */
export const childQuestionSchema = z.object({
  type: z.enum(CHILD_QUESTION_TYPE_ENUM),
  sortOrder: z.number().int().min(0),
  content: z.string().min(1),
  options: z.string().min(1),
  answer: z.string().min(1),
  difficulty: z.number().int().min(1).max(10),
  // Which of the 題組's concepts *this* sub-question tests, so a reader
  // sees one concept on the sub-question it belongs to instead of all of
  // the group's on every one of them.
  //
  // Additive, never a replacement for the parent's: createOneQuestion
  // merges these into the parent's own set. Optional because neither the
  // extraction prompt's older output nor a hand-pasted batch carries it,
  // and a required field would reject both.
  conceptIds: z.array(z.number().int().positive()).optional(),
});

// "solution" is accepted (Gemini's output includes it) but never
// persisted -- there's no column for it on the question table, matching
// the legacy createQuestion's behavior of silently dropping it too.
const questionItemSchema = z.object({
  type: z.enum(QUESTION_TYPE_ENUM),
  content: z.string().optional(),
  options: z.string().optional(),
  answer: z.string().optional(),
  solution: z.string().optional(),
  difficulty: z.number().int().min(1).max(10),
  tagIds: z.array(z.number().int().positive()).optional(),
  conceptIds: z.array(z.number().int().positive()).min(1),
  childQuestions: z.array(childQuestionSchema).optional(),
});

// A batch: every question in it shares the same subject and exam (the
// admin picks those once for the whole paste), submitted together as one
// request so the whole batch commits or none of it does -- this route
// runs inside the transaction middleware already, so a thrown error on
// question N rolls back questions 0..N-1 in the same batch automatically.
export const questionBodySchema = z.object({
  subjectId: z.number().int().positive(),
  examId: z.number().int().positive(),
  questions: z.array(questionItemSchema).min(1),
});

// Update is scalar-fields-plus-exam only -- subjectId is deliberately not
// editable here, since tag/concept links are validated against it and
// changing it out from under an existing question would silently orphan
// those links. Tag/concept links get their own relation endpoints below,
// same split as subject's PUT /:id vs PUT /:id/category.
export const questionUpdateBodySchema = z.object({
  type: z.enum(QUESTION_TYPE_ENUM),
  content: z.string().optional(),
  options: z.string().optional(),
  answer: z.string().optional(),
  difficulty: z.number().int().min(1).max(10),
  examId: z.number().int().positive(),
});

export const questionTagBodySchema = z.object({
  tagIds: z.array(z.number().int().positive()),
});

export const questionConceptBodySchema = z.object({
  conceptIds: z.array(z.number().int().positive()).min(1),
});

export const questionEnabledBodySchema = z.object({
  enabled: z.boolean(),
});

// What Gemini accepts as inline image data, minus the video/audio types
// that make no sense for a question. application/pdf stays in the list
// because a screenshot pasted into a PDF viewer, or a one-page export of
// a single question, is the same job as a PNG of it.
const QUESTION_IMAGE_MIME_TYPES = [
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/heic',
  'image/heif',
  'application/pdf',
] as const;

// One upload is neither one question nor one image: a screenshot can hold
// several questions, and one long question is often screenshotted in two
// or three crops (stem, then options) that the prompt tells the model to
// merge. Three is enough for both and far below what would trouble API
// Gateway's 10MB body cap,
// which base64's 4/3 inflation would otherwise bring into play. Rejecting
// oversize here turns an opaque gateway-level 413 into a normal 400.
const MAX_QUESTION_IMAGES = 3;
const MAX_QUESTION_IMAGE_BASE64_LENGTH = 2_500_000;

// Browsers hand back either a bare base64 string or a full data URL
// depending on how the file was read, and both are normalized here
// rather than pushed onto every caller. Whitespace goes too: base64 from
// a line-wrapping encoder is still valid input, just not to Gemini.
const base64ImageSchema = z
  .string()
  .min(1)
  .max(MAX_QUESTION_IMAGE_BASE64_LENGTH)
  .transform((value) => value.replace(/^data:[^;,]*;base64,/, '').replace(/\s+/g, ''))
  .refine((value) => value.length > 0 && /^[A-Za-z0-9+/]+={0,2}$/.test(value), {
    message: 'data must be base64 or a base64 data URL',
  });

// Narrower than QUESTION_IMAGE_MIME_TYPES on purpose. Those feed Gemini,
// which only has to *read* the file; these end up in an <img> a student
// looks at, so the type has to render in every browser. PDF cannot be an
// img source at all, and HEIC/HEIF only decode on Apple platforms -- both
// would upload happily and then display as nothing.
const QUESTION_FIGURE_MIME_TYPES = ['image/jpeg', 'image/png', 'image/webp'] as const;

const FIGURE_EXTENSIONS: Record<(typeof QUESTION_FIGURE_MIME_TYPES)[number], string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
};

export const questionFigureBodySchema = z.object({
  mimeType: z.enum(QUESTION_FIGURE_MIME_TYPES),
  data: base64ImageSchema,
});

export const questionImageBodySchema = z.object({
  subjectId: z.number().int().positive(),
  images: z
    .array(
      z.object({
        mimeType: z.enum(QUESTION_IMAGE_MIME_TYPES),
        data: base64ImageSchema,
      })
    )
    .min(1)
    .max(MAX_QUESTION_IMAGES),
  // Per-question notes the static prompt can't anticipate. Optional.
  note: z.string().max(1000).optional(),
});

// The shape the extraction prompt (QUESTION.md) promises back. It is
// deliberately looser than questionItemSchema above: this endpoint
// produces a *draft* for an admin to review in the preview page, so a
// question the model couldn't assign a concept to should still come back
// for editing rather than sink the whole paper. `.nullish()` throughout
// because the prompt's GROUP example emits explicit nulls for the fields
// that don't apply to a group parent.
const aiChildQuestionSchema = z.object({
  type: z.enum(CHILD_QUESTION_TYPE_ENUM),
  sortOrder: z.number().int().min(0),
  content: z.string().min(1),
  options: z.string().min(1),
  answer: z.string().min(1),
  difficulty: z.number().int().min(1).max(10),
  // Narrower than it looks: the prompt asks for a subset of the parent's
  // conceptIds, but nothing here enforces that, and nothing needs to --
  // createOneQuestion merges whatever arrives into the parent's set, so a
  // child naming a concept the parent omitted adds it rather than
  // contradicting it.
  conceptIds: z.array(z.number().int()).nullish(),
});

const aiQuestionSchema = z.object({
  type: z.enum(QUESTION_TYPE_ENUM),
  content: z.string().min(1),
  options: z.string().nullish(),
  answer: z.string().nullish(),
  difficulty: z.number().int().min(1).max(10),
  conceptIds: z.array(z.number().int()).nullish(),
  // Optional in the prompt too, and only here: question_tag is only ever
  // written for a top-level row, so there is no child counterpart to this
  // the way there is for conceptIds.
  tagIds: z.array(z.number().int()).nullish(),
  childQuestions: z.array(aiChildQuestionSchema).nullish(),
});

// Exported for the unit test -- it's the contract with the model, and
// the thing most likely to drift when QUESTION.md gets edited.
export const questionImageAiSchema = z.array(aiQuestionSchema);

// The same contract again, as the JSON Schema handed to the model so it
// can only *emit* this shape in the first place -- questionImageAiSchema
// above stays as the check on what actually comes back, since structured
// output constrains the grammar but the endpoint still shouldn't trust an
// upstream service blindly. The two are hand-kept in sync; edit together.
//
// Written out rather than derived from the zod schema because zod 3 has no
// JSON Schema export, and the converters' output (with its $schema, $refs
// and nullable unions) strays outside the subset Gemini's responseJsonSchema
// accepts. Nullable fields are modelled as simply "not required" here --
// that subset has no clean nullable, and the zod schema's .nullish()
// tolerates an explicit null anyway if one slips through.
export const questionImageResponseJsonSchema = {
  type: 'array',
  items: {
    type: 'object',
    properties: {
      type: { type: 'string', enum: [...QUESTION_TYPE_ENUM] },
      content: { type: 'string' },
      options: { type: 'string' },
      answer: { type: 'string' },
      difficulty: { type: 'integer', minimum: 1, maximum: 10 },
      conceptIds: { type: 'array', items: { type: 'integer' } },
      tagIds: { type: 'array', items: { type: 'integer' } },
      childQuestions: {
        type: 'array',
        items: {
          type: 'object',
          properties: {
            type: { type: 'string', enum: [...CHILD_QUESTION_TYPE_ENUM] },
            sortOrder: { type: 'integer', minimum: 0 },
            content: { type: 'string' },
            options: { type: 'string' },
            answer: { type: 'string' },
            difficulty: { type: 'integer', minimum: 1, maximum: 10 },
            conceptIds: { type: 'array', items: { type: 'integer' } },
          },
          required: ['type', 'sortOrder', 'content', 'options', 'answer', 'difficulty'],
        },
      },
    },
    required: ['type', 'content', 'difficulty'],
  },
};

/**
 * Loads everything the extraction prompt is built from.
 *
 * Shared by POST /image and GET /image/prompt deliberately: the whole
 * value of handing the prompt out is that it is the *same* prompt the API
 * would have sent, so a divergence here would silently make the manual
 * fallback produce different JSON than the automatic path.
 */
const loadPromptInputs = async (db: Db, subjectId: number) => {
  const [subject] = await db.select().from(subjectTable).where(eq(subjectTable.id, subjectId));
  if (subject === undefined) throw new NotFoundError(`subject ${subjectId} not found`);

  // Resolved from the DB rather than accepted from the client: the
  // prompt makes the model pick conceptIds out of this list, so the
  // same list doubles as the allowlist its answer is filtered against.
  const concepts = await db
    .select({ id: conceptTable.id, name: conceptTable.name })
    .from(conceptTable)
    .innerJoin(conceptGroupTable, eq(conceptGroupTable.id, conceptTable.conceptGroupId))
    .where(eq(conceptGroupTable.subjectId, subjectId));
  // The extraction prompt refuses to start without a concept list, so
  // there's nothing to gain by spending an AI call to find that out.
  if (concepts.length === 0)
    throw new BadRequestError(`subject ${subjectId} has no concepts to assign questions to`);

  // Same round trip as the concepts and for the same two reasons, but
  // without the guard above it: tagIds is optional, so a subject with no
  // tags is a normal subject, and the prompt just leaves the list out.
  const tags = await db
    .select({ id: tagTable.id, name: tagTable.name })
    .from(tagTable)
    .where(eq(tagTable.subjectId, subjectId));

  return { subject, concepts, tags };
};

const QUESTION_SORT_COLUMNS = {
  id: questionTable.id,
  subject: subjectTable.name,
  type: questionTable.type,
  difficulty: questionTable.difficulty,
};

// The admin list's filters are one id per dimension, not the comma-joined
// lists /count and /adaptive take: those exist so a practice session can
// draw from several exams at once, whereas this page is someone looking
// for a particular question. Dimensions combine with AND, so picking an
// exam and a concept narrows to questions carrying both.
//
// categoryId filters by the *subject's* category, since a question has no
// category of its own; the other three are links on the question itself.
export const questionListQuerySchema = z.object({
  limit: z.coerce.number().int().positive().max(MAX_LIMIT).optional().default(DEFAULT_LIMIT),
  offset: z.coerce.number().int().min(0).optional().default(0),
  sort: z.enum(['id', 'subject', 'type', 'difficulty']).optional().default('id'),
  order: z.enum(['asc', 'desc']).optional().default('desc'),
  categoryId: z.coerce.number().int().positive().optional(),
  subjectId: z.coerce.number().int().positive().optional(),
  examId: z.coerce.number().int().positive().optional(),
  conceptId: z.coerce.number().int().positive().optional(),
  tagId: z.coerce.number().int().positive().optional(),
});

// imageCount matters because the prompt says something different once
// there is more than one image ("these N images are one upload: merge the
// crops of a single question, keep independent questions apart") -- a
// prompt fetched for 1 image and then used with 3 crops would invite
// exactly the mistake that wording exists to prevent.
export const questionImagePromptQuerySchema = z.object({
  subjectId: z.coerce.number().int().positive(),
  imageCount: z.coerce.number().int().positive().max(10).optional().default(1),
  note: z.string().optional(),
});

// A practice session's 題型 filter, comma-joined ("SINGLE,MULTIPLE").
//
// Unlike the exam/concept/tag filters these are not ids but the
// question.type values themselves, so they are checked against the six
// known types rather than passed through: an unknown type is a client
// bug, and matching nothing would hide it behind a page that merely says
// no questions are available.
//
// Matched against the type of the row actually served, which for a 題組
// is GROUP -- picking 單選題 does not pull in a 題組 whose children are
// all SINGLE, and GROUP is its own filter option.
export const parseTypeList = (value: string | undefined) =>
  value
    ? value
        .split(',')
        .map((type) => type.trim())
        .filter((type) => type !== '')
    : [];

const questionTypesParamSchema = z
  .string()
  .refine(
    (value) => parseTypeList(value).every((type) => QUESTION_TYPE_ENUM.some((known) => known === type)),
    `types must be a comma-joined list of ${QUESTION_TYPE_ENUM.join(', ')}`
  )
  .optional();

export const questionCountQuerySchema = z.object({
  subjectId: z.coerce.number().int().positive(),
  examIds: z.string().optional(),
  conceptIds: z.string().optional(),
  tagIds: z.string().optional(),
  types: questionTypesParamSchema,
});

// Exported for reuse by /reply, which resolves the same comma-joined
// exam/tag id lists to question-id sets for its own filtering.
export const parseIdList = (value: string | undefined) =>
  value ? value.split(',').map(Number) : [];

// A generous but bounded upper limit -- the legacy endpoint had no cap at
// all, but nothing in the app ever requests more than 10 at a time (the
// practice-page buttons are 1/2/5/10), so this just guards against a
// stray client request driving candidate-query sizes way up.
export const questionAdaptiveQuerySchema = z.object({
  subjectId: z.coerce.number().int().positive(),
  examIds: z.string().optional(),
  conceptIds: z.string().optional(),
  tagIds: z.string().optional(),
  types: questionTypesParamSchema,
  count: z.coerce.number().int().positive().max(50).optional().default(1),
});

/**
 * The question type, as a string rather than the six-value union.
 *
 * Every write path validates against `['GROUP', 'SINGLE', 'MULTIPLE',
 * 'TRUE_FALSE', 'FILL', 'CLOZE']`, but the column is a `varchar` and
 * these rows predate this backend, so a response cannot *promise* one of
 * the six. The hand-written type this replaced declared the union,
 * which was a narrower claim than the data supports -- a client
 * narrowing on it would be trusting a constraint the database does not
 * hold.
 */
const questionTypeSchema = z
  .string()
  .describe(
    'GROUP, SINGLE, MULTIPLE, TRUE_FALSE, FILL or CLOZE. Every write validates against those six; the column is a varchar, so a reader should not assume it'
  );

const namedSchema = z.object({ id: z.number().int(), name: z.string() });

/**
 * One sub-question of a 題組, as this API reports it.
 *
 * Deliberately not a whole question: a child carries no exam, tag or
 * concept links of its own (those only ever live on the top-level row),
 * no uuid, and no Facebook post id.
 */
export const questionDetailChildSchema = z.object({
  id: z.number().int(),
  type: questionTypeSchema,
  sortOrder: z.number().int().nullable(),
  content: z.string().nullable(),
  options: z.string().nullable(),
  answer: z.string().nullable(),
  difficulty: z.number().int(),
  adjustedDifficulty: z.number(),
  concept: z
    .array(namedSchema.extend({ conceptGroup: namedSchema }))
    .describe(
      "The concepts this sub-question tests -- always a subset of the parent's, which holds the union of its own and every child's. Empty when the 題組 was authored without per-child concepts, which is every question created before 2026-11-22; read the parent's `concept` in that case. exam and tag stay parent-only"
    ),
}).openapi({ ref: 'QuestionDetailChild' });

/**
 * A question as every response that embeds one reports it.
 *
 * The shared shape behind `/api/question/adaptive`, `/api/reply` and
 * `/api/wrong-question`, which is why it is a schema here rather than in
 * any one of them -- see "The OpenAPI document" in AGENTS.md. The
 * question group's own routes are not migrated yet; this is the piece
 * the other two needed.
 */
export const questionDetailSchema = z.object({
  id: z.number().int(),
  uuid: z.string(),
  subjectId: z.number().int(),
  parentId: z.number().int().nullable(),
  fbPostId: z
    .string()
    .nullable()
    .describe(
      'The Facebook post this was published as, which is what the 討論區 link is built from. Only ever set on a top-level question: facebookPoster renders a group and its children into one image and writes the id back to the parent, so a child reads its parent'
    ),
  isGroup: z.boolean(),
  type: questionTypeSchema,
  sortOrder: z.number().int().nullable(),
  content: z.string().nullable(),
  options: z.string().nullable(),
  answer: z
    .string()
    .nullable()
    .describe('The answer key. Present on every read of this shape -- see AGENTS.md'),
  difficulty: z.number().int().describe('1-10, as authored'),
  adjustedDifficulty: z
    .number()
    .describe('Moves with how people actually score; a group averages its children'),
  exam: z.array(namedSchema),
  tag: z.array(namedSchema),
  concept: z.array(namedSchema.extend({ conceptGroup: namedSchema })),
  children: z
    .array(questionDetailChildSchema)
    .describe('Empty unless this is a 題組; the children of one carry the questions'),
}).openapi({ ref: 'QuestionDetail' });

export type QuestionDetailChildDto = z.infer<typeof questionDetailChildSchema>;

export type QuestionDetailDto = z.infer<typeof questionDetailSchema>;

// Builds full nested DTOs only for the ids passed in -- the adaptive
// selection below deliberately keeps its candidate-scoring queries to
// just question.id, and only calls this once, for the small final set of
// chosen ids, rather than eager-loading every candidate it examines
// along the way. Exported for reuse by /reply, which needs the same
// nested exam/tag/concept shape for its history listing.
export const buildQuestionDtos = async (db: Db, ids: number[]) => {
  const dtoById = new Map<number, QuestionDetailDto>();
  if (ids.length === 0) return dtoById;

  const rows = await db.select().from(questionTable).where(inArray(questionTable.id, ids));
  const childRows = await db
    .select()
    .from(questionTable)
    .where(inArray(questionTable.parentId, ids))
    .orderBy(asc(questionTable.sortOrder));
  const examLinks = await db
    .select({ questionId: questionExamTable.questionId, id: examTable.id, name: examTable.name })
    .from(questionExamTable)
    .innerJoin(examTable, eq(examTable.id, questionExamTable.examId))
    .where(inArray(questionExamTable.questionId, ids));
  const tagLinks = await db
    .select({ questionId: questionTagTable.questionId, id: tagTable.id, name: tagTable.name })
    .from(questionTagTable)
    .innerJoin(tagTable, eq(tagTable.id, questionTagTable.tagId))
    .where(inArray(questionTagTable.questionId, ids));
  const conceptLinks = await db
    .select({
      questionId: questionConceptTable.questionId,
      id: conceptTable.id,
      name: conceptTable.name,
      conceptGroupId: conceptGroupTable.id,
      conceptGroupName: conceptGroupTable.name,
    })
    .from(questionConceptTable)
    .innerJoin(conceptTable, eq(conceptTable.id, questionConceptTable.conceptId))
    .innerJoin(conceptGroupTable, eq(conceptGroupTable.id, conceptTable.conceptGroupId))
    // Children included, not just the ids asked for: a sub-question
    // carries its own subset of the group's concepts and shows them on
    // its own row. exam/tag stay parent-only, so those two queries above
    // are deliberately not widened the same way.
    .where(
      inArray(questionConceptTable.questionId, [...ids, ...childRows.map((child) => child.id)])
    );

  const examsByQuestion = new Map<number, { id: number; name: string }[]>();
  for (const link of examLinks) {
    const list = examsByQuestion.get(link.questionId) ?? [];
    list.push({ id: link.id, name: link.name });
    examsByQuestion.set(link.questionId, list);
  }
  const tagsByQuestion = new Map<number, { id: number; name: string }[]>();
  for (const link of tagLinks) {
    const list = tagsByQuestion.get(link.questionId) ?? [];
    list.push({ id: link.id, name: link.name });
    tagsByQuestion.set(link.questionId, list);
  }
  const conceptsByQuestion = new Map<number, QuestionDetailDto['concept']>();
  for (const link of conceptLinks) {
    const list = conceptsByQuestion.get(link.questionId) ?? [];
    list.push({
      id: link.id,
      name: link.name,
      conceptGroup: { id: link.conceptGroupId, name: link.conceptGroupName },
    });
    conceptsByQuestion.set(link.questionId, list);
  }

  // Built after conceptsByQuestion rather than next to childRows, since
  // each child now reads its own entry out of it.
  const childrenByParent = new Map<number, QuestionDetailChildDto[]>();
  for (const child of childRows) {
    const list = childrenByParent.get(child.parentId!) ?? [];
    list.push({
      id: child.id,
      type: child.type,
      sortOrder: child.sortOrder,
      content: child.content,
      options: child.options,
      answer: child.answer,
      difficulty: child.difficulty,
      adjustedDifficulty: child.adjustedDifficulty,
      concept: conceptsByQuestion.get(child.id) ?? [],
    });
    childrenByParent.set(child.parentId!, list);
  }

  for (const row of rows)
    dtoById.set(row.id, {
      id: row.id,
      uuid: row.uuid,
      subjectId: row.subjectId,
      parentId: row.parentId,
      fbPostId: row.fbPostId,
      isGroup: row.isGroup,
      type: row.type,
      sortOrder: row.sortOrder,
      content: row.content,
      options: row.options,
      answer: row.answer,
      difficulty: row.difficulty,
      adjustedDifficulty: row.adjustedDifficulty,
      exam: examsByQuestion.get(row.id) ?? [],
      tag: tagsByQuestion.get(row.id) ?? [],
      concept: conceptsByQuestion.get(row.id) ?? [],
      children: childrenByParent.get(row.id) ?? [],
    });

  return dtoById;
};

// Removes and returns one random element from arr in O(1) -- swaps the
// picked slot with the last element instead of the naive
// Array.from(map.values())[randomIndex] + Map.delete approach (which
// rebuilds the whole array on every single pick).
const pickRandom = (arr: number[]) => {
  const index = Math.floor(Math.random() * arr.length);
  const picked = arr[index];
  arr[index] = arr[arr.length - 1];
  arr.pop();
  return picked;
};

type QuestionItem = z.infer<typeof questionItemSchema>;

/**
 * Records that a question's Facebook post no longer matches the question,
 * and re-arms the poller to deal with it.
 *
 * `repost: true` (a content edit) drops the post id, which puts the
 * question back in the posting queue: Graph API can edit a post's text
 * but has no endpoint that replaces a published photo, so a new image
 * means a new post. The old post is deliberately left on the page --
 * deleting it would take its comments with it -- it just stops being
 * what 討論區 links to. Otherwise only the caption is stale, and the
 * poller rewrites it in place.
 *
 * Always aimed at the top-level row: fb_post_id only ever lives there,
 * and the caption is built from the parent's own links, so an edit to a
 * child is an edit to its parent's post.
 *
 * Both writes are unconditional rather than diffed against what the
 * links were, because the admin page saves all of content, tags and
 * concepts on every edit (QuestionClient's handleSave) -- with one
 * exception, below, where the cost of a false positive is a duplicate
 * post rather than a redundant API call.
 */
const markFacebookPostStale = async (
  db: Db,
  question: { id: number; parentId: number | null },
  { repost = false }: { repost?: boolean } = {}
) => {
  await db
    .update(questionTable)
    .set({
      fbCaptionDirty: true,
      ...(repost ? { fbPostId: null } : {}),
      updatedAt: new Date(),
    })
    .where(eq(questionTable.id, question.parentId ?? question.id));
  // Best-effort, same as everywhere else this is called: the rule
  // disarms itself when it runs out of work, so a failure here only
  // means the change waits for the next thing that arms it.
  await enableFacebookEventBridge();
};

const validateExamForSubject = async (db: Db, subjectId: number, examId: number) => {
  const [exam] = await db.select().from(examTable).where(eq(examTable.id, examId));
  if (exam === undefined) throw new NotFoundError(`exam ${examId} not found`);
  const [examLink] = await db
    .select()
    .from(examSubjectTable)
    .where(
      and(eq(examSubjectTable.examId, examId), eq(examSubjectTable.subjectId, subjectId))
    );
  if (examLink === undefined)
    throw new BadRequestError('exam does not belong to the specified subject');
};

const validateTagsForSubject = async (db: Db, subjectId: number, tagIds: number[]) => {
  const tagIdsSet = [...new Set(tagIds)];
  const tags =
    tagIdsSet.length > 0
      ? await db.select().from(tagTable).where(inArray(tagTable.id, tagIdsSet))
      : [];
  if (tags.length !== tagIdsSet.length)
    throw new BadRequestError('some tags do not exist');
  for (const tag of tags)
    if (tag.subjectId !== subjectId)
      throw new BadRequestError('tag does not belong to the specified subject');
  return tags;
};

const validateConceptsForSubject = async (db: Db, subjectId: number, conceptIds: number[]) => {
  const conceptIdsSet = [...new Set(conceptIds)];
  const concepts = await db
    .select()
    .from(conceptTable)
    .where(inArray(conceptTable.id, conceptIdsSet));
  if (concepts.length !== conceptIdsSet.length)
    throw new BadRequestError('some concepts do not exist');
  const conceptGroups = await db
    .select()
    .from(conceptGroupTable)
    .where(
      inArray(
        conceptGroupTable.id,
        [...new Set(concepts.map((concept) => concept.conceptGroupId))]
      )
    );
  const conceptGroupById = new Map(conceptGroups.map((g) => [g.id, g]));
  for (const concept of concepts) {
    const group = conceptGroupById.get(concept.conceptGroupId);
    if (group === undefined || group.subjectId !== subjectId)
      throw new BadRequestError('concept does not belong to the specified subject');
  }
  return concepts;
};

const createOneQuestion = async (
  db: Db,
  subjectId: number,
  examId: number,
  item: QuestionItem
) => {
  const tags = await validateTagsForSubject(db, subjectId, item.tagIds ?? []);

  // The parent gets the union of its own concepts and every child's.
  //
  // That merge is the whole reason a per-child concept changes nothing
  // else. Every concept filter in this file -- the admin list, /count,
  // and the adaptive candidate pools -- resolves question_concept against
  // *top-level* rows (`parent_id IS NULL`), so a concept that existed
  // only on a child would be invisible to all three, and a 題組 whose
  // concepts had all moved down to its children would stop being served
  // at all, filter or no filter: the unfiltered path walks the same
  // per-concept pools. The children's own links are purely additive.
  const childConceptIds = (item.childQuestions ?? []).flatMap((child) => child.conceptIds ?? []);
  const conceptIdsSet = [...new Set([...item.conceptIds, ...childConceptIds])];
  // One call covers the children's ids too, since they are in the set.
  await validateConceptsForSubject(db, subjectId, conceptIdsSet);

  // Once per concept on the merged set, and deliberately *not* again for
  // the per-child links inserted below. numberOfQuestions weights
  // adaptive selection, which serves top-level rows, so it counts
  // questions a user can actually be given: a 題組 is one of those
  // however many of its children name the same concept. Counting the
  // children would inflate that concept's share of the candidate pool by
  // the size of the group.
  for (const conceptId of conceptIdsSet)
    await db
      .update(conceptTable)
      .set({ numberOfQuestions: sql`${conceptTable.numberOfQuestions} + 1` })
      .where(eq(conceptTable.id, conceptId));

  const now = new Date();
  const [{ insertId: questionId }] = await db.insert(questionTable).values({
    uuid: randomUUID(),
    subjectId,
    parentId: null,
    fbPostId: null,
    isGroup: item.type === 'GROUP',
    type: item.type,
    sortOrder: null,
    content: item.content ?? null,
    options: item.options ?? null,
    answer: item.answer ?? null,
    difficulty: item.difficulty,
    adjustedDifficulty: item.difficulty,
    // Live on creation. The review an admin does happens before this
    // point -- in the preview on /admin/subject/new-question -- so a
    // second manual flip afterwards was pure friction, and forgetting it
    // silently stopped the Facebook auto-poster, which disarms its own
    // schedule when it finds nothing enabled to post. Set explicitly
    // rather than left to the column default, which stays 0 so a
    // hand-written INSERT never publishes by accident.
    enabled: true,
    createdAt: now,
    updatedAt: now,
  });

  await db.insert(questionExamTable).values({ questionId, examId });
  if (tags.length > 0)
    await db
      .insert(questionTagTable)
      .values(tags.map((tag) => ({ questionId, tagId: tag.id })));
  await db
    .insert(questionConceptTable)
    .values(conceptIdsSet.map((conceptId) => ({ questionId, conceptId })));

  // Each child gets its own difficulty (from its own request field)
  // rather than reusing the parent's -- unlike the legacy
  // createQuestion, which always assigns the parent's difficulty to
  // every child regardless of what was submitted for it. That looks
  // like an oversight there (the field exists on the child schema
  // specifically to be used), so it isn't replicated here.
  const childIds: number[] = [];
  for (const child of item.childQuestions ?? []) {
    const [{ insertId: childId }] = await db.insert(questionTable).values({
      uuid: randomUUID(),
      subjectId,
      parentId: questionId,
      fbPostId: null,
      isGroup: false,
      // Mirrors the parent (always true here), and PUT /:id/enabled
      // keeps them in step afterwards. Nothing filters children on it --
      // they're only ever reached through the parent -- but a child row
      // contradicting its parent would be a trap for the next query
      // written against this table.
      enabled: true,
      type: child.type,
      sortOrder: child.sortOrder,
      content: child.content,
      options: child.options,
      answer: child.answer,
      difficulty: child.difficulty,
      adjustedDifficulty: child.difficulty,
      createdAt: now,
      updatedAt: now,
    });
    childIds.push(childId);

    // Already validated as part of the merged set above, so no second
    // round trip. Nothing to do when the child named no concepts: it then
    // shows the parent's, which is how every 題組 authored before
    // 2026-11-22 behaves.
    const childConceptIdsSet = [...new Set(child.conceptIds ?? [])];
    if (childConceptIdsSet.length > 0)
      await db
        .insert(questionConceptTable)
        .values(childConceptIdsSet.map((conceptId) => ({ questionId: childId, conceptId })));
  }

  const createdRows = await db
    .select()
    .from(questionTable)
    .where(inArray(questionTable.id, [questionId, ...childIds]));
  const rowById = new Map(createdRows.map((row) => [row.id, row]));
  return [questionId, ...childIds].map((id) => rowById.get(id)!);
};

/**
 * A question row as this API reports it.
 *
 * Eighteen fields, which is one fewer than the table has: `question`
 * also carries `duration_median_ms`, the per-question median reply time
 * the points time-weight reads (see questionStat.ts). Three handlers
 * used to send it, because they returned `db.select()` unexamined --
 * described by no type, read by no client, and publicly readable, since
 * `adminAuth` lets GET through. The same leak `subject` had.
 */
export const questionRowSchema = z.object({
  id: z.number().int(),
  uuid: z.string(),
  subjectId: z.number().int(),
  parentId: z.number().int().nullable(),
  fbPostId: z
    .string()
    .nullable()
    .describe('Only ever set on a top-level question -- a child reads its parent'),
  isGroup: z.boolean(),
  enabled: z
    .boolean()
    .describe(
      'The admin review gate. Only enabled questions are ever served by GET /adaptive, so anything the practice UI sees has this true; the admin list shows both'
    ),
  type: questionTypeSchema,
  sortOrder: z.number().int().nullable(),
  content: z.string().nullable(),
  options: z.string().nullable(),
  answer: z.string().nullable(),
  difficulty: z.number().int().describe('1-10, as authored'),
  attempCount: z
    .number()
    .int()
    .describe('Misspelled to match the column. How many times this was practised'),
  scoringTotal: z.number().int(),
  adjustedDifficulty: z.number(),
  createdAt: z.string().nullable().describe('ISO 8601'),
  updatedAt: z.string().nullable().describe('ISO 8601'),
}).openapi({ ref: 'QuestionRow' });

/**
 * Serialises a question row.
 *
 * The dates are converted here rather than left to `c.json`, and the
 * fields are listed rather than spread: `satisfies` would not catch an
 * extra column on its own, since a row with extra properties is still
 * assignable. That is how the median got out.
 */
const toQuestionRowDto = (
  row: typeof questionTable.$inferSelect
): z.infer<typeof questionRowSchema> => ({
  id: row.id,
  uuid: row.uuid,
  subjectId: row.subjectId,
  parentId: row.parentId,
  fbPostId: row.fbPostId,
  isGroup: row.isGroup,
  enabled: row.enabled,
  type: row.type,
  sortOrder: row.sortOrder,
  content: row.content,
  options: row.options,
  answer: row.answer,
  difficulty: row.difficulty,
  attempCount: row.attempCount,
  scoringTotal: row.scoringTotal,
  adjustedDifficulty: row.adjustedDifficulty,
  createdAt: row.createdAt?.toISOString() ?? null,
  updatedAt: row.updatedAt?.toISOString() ?? null,
});

/**
 * One row of the admin list.
 *
 * Note `subject`: a **name**, not the `Subject` object the hand-written
 * `Question` declared. A client reading `question.subject.name` here
 * would get undefined. `childCount` and `categories` were not on that
 * type at all -- this row has never been a trimmed `Question`.
 */
export const adminQuestionRowSchema = z.object({
  id: z.number().int(),
  subjectId: z.number().int(),
  subject: z.string().describe("The subject's name"),
  type: questionTypeSchema,
  content: z.string().nullable(),
  options: z.string().nullable(),
  answer: z.string().nullable(),
  difficulty: z.number().int(),
  isGroup: z.boolean(),
  enabled: z.boolean(),
  childCount: z
    .number()
    .int()
    .describe('Sub-questions under this one -- how the admin sees a 題組 holds more than its stem'),
  categories: z
    .array(z.string())
    .describe(
      "The subject's category names. An array because subject-to-category is many-to-many, and empty for a subject filed under none"
    ),
}).openapi({ ref: 'AdminQuestionRow' });

export const getQuestionListResponseSchema = z.object({
  data: z.array(adminQuestionRowSchema),
  paginate: paginationSchema,
});

export const getQuestionCountResponseSchema = z.object({
  total: z
    .number()
    .int()
    .describe(
      'Servable top-level questions matching the filters: enabled only, and a 題組 counts once. The same definition GET /api/info/stats uses'
    ),
});

export const getQuestionAdaptiveResponseSchema = z
  .array(questionDetailSchema)
  .describe(
    'The chosen questions, **with every answer masked**: each is replaced by bullets of the same length, so a client can still tell whether to render an answer input and how many blanks a FILL question has, without being handed the key'
  );

export const getQuestionByIdResponseSchema = questionRowSchema.extend({
  examId: z
    .number()
    .int()
    .nullable()
    .describe('A question only ever has one exam in practice, despite the M:N schema'),
  tagIds: z.array(z.number().int()),
  conceptIds: z.array(z.number().int()),
  children: z
    .array(questionDetailChildSchema)
    .describe(
      "A 題組's sub-questions, so an admin preview shows what a user is actually given. Empty for a standalone question. Each carries its own concepts (a subset of the parent's); exam and tag links stay parent-only"
    ),
});

export const postQuestionResponseSchema = z
  .array(z.array(questionRowSchema))
  .describe(
    'One array per submitted question, each holding the question itself followed by its children. Nested, not flat: a 題組 and its sub-questions are one submission'
  );

export const postQuestionFigureResponseSchema = z.object({
  url: z
    .string()
    .describe(
      "The stored figure's URL, to drop into the question's HTML in place of an img-placeholder-N. Nothing is written to the database: the URL only becomes part of a question when the reviewed JSON is POSTed to /api/question"
    ),
});

export const getQuestionImagePromptResponseSchema = z.object({
  subjectId: z.number().int(),
  subjectName: z.string(),
  imageCount: z.number().int(),
  systemInstruction: z.string(),
  userPrompt: z
    .string()
    .describe(
      'Returned as two parts rather than pre-joined: a GUI with its own system-instruction field reproduces the automatic path exactly when each half goes in its own box'
    ),
});

export const postQuestionImageResponseSchema = z.object({
  subjectId: z.number().int(),
  questions: z
    .array(
      z.object({
        type: z.string(),
        content: z.string(),
        options: z.string().optional(),
        answer: z.string().optional(),
        difficulty: z.number().int(),
        conceptIds: z
          .array(z.number().int())
          .describe('Ids the model invented are dropped, not rejected -- the admin re-picks anyway'),
        tagIds: z
          .array(z.number().int())
          .optional()
          .describe(
            'Same allowlist as conceptIds, but absent rather than [] when nothing was picked -- tags are optional end to end, and the preview page reads an absent field as "keep whatever the admin picked"'
          ),
        childQuestions: z
          .array(
            z.object({
              type: z.string(),
              sortOrder: z.number().int(),
              content: z.string(),
              options: z.string(),
              answer: z.string(),
              difficulty: z.number().int(),
            })
          )
          .optional(),
      })
    )
    .describe(
      "A draft for a human to review and edit, shaped to drop straight into POST /api/question's `questions` field. Nothing is written, which is why this is a 200 with no ids"
    ),
});

export const putQuestionEnabledResponseSchema = z.object({
  id: z.number().int(),
  enabled: z.boolean(),
});

export const questionTagResponseSchema = z.object({ tagIds: z.array(z.number().int()) });

export const questionConceptResponseSchema = z.object({
  conceptIds: z.array(z.number().int()),
});

/**
 * The OpenAPI entries for the routes below.
 *
 * Hoisted out of the route definitions so the handlers keep their own
 * indentation; `describeRoute` is middleware, so where it is
 * constructed makes no difference.
 *
 * Three different gates in one group, and each route says which:
 * `adminAuth` covers the group and checks POST/PUT/DELETE only, so the
 * reads here answer without credentials; `/adaptive` adds requireUser;
 * `/image/prompt` is behind requireAdmin, because it would otherwise be
 * an open GET handing out a subject's whole concept list and the full
 * model instruction.
 */
const READ_OPEN =
  'Reads in this group need no credentials: `adminAuth` gates POST/PUT/DELETE only.';

const listDoc = describeRoute({
  summary: 'List questions for the admin catalogue',
  description: `${READ_OPEN} Top-level questions only -- a 題組's children have no meaning without their parent, and \`childCount\` is how the admin sees there is more to one than its stem. Paginated and filterable by category, subject, exam, concept or tag.`,
  tags: ['question'],
  responses: {
    200: {
      description: 'One page of questions',
      content: { 'application/json': { schema: resolver(getQuestionListResponseSchema) } },
    },
    400: { description: 'limit beyond the cap, or a malformed sort, order or filter' },
  },
});

const countDoc = describeRoute({
  summary: 'How many questions match a filter',
  description: `${READ_OPEN} What the practice page shows as "questions available", so it counts only what GET /adaptive would actually serve: enabled, top-level, and a 題組 once.`,
  tags: ['question'],
  responses: {
    200: {
      description: 'The count',
      content: { 'application/json': { schema: resolver(getQuestionCountResponseSchema) } },
    },
    400: { description: 'subjectId missing, or a malformed id or type list' },
  },
});

const adaptiveDoc = describeRoute({
  summary: 'Questions to practise next',
  description:
    "Behind requireUser, on top of the group's adminAuth. Chooses by the caller's per-concept mastery, avoids what they have just seen, and marks each one pending so a second fetch before the answer lands does not hand out different work. **Every answer comes back masked** -- bullets of the same length -- because the caller has not answered yet; the history and review endpoints send the real key, this one must not.",
  tags: ['question'],
  responses: {
    200: {
      description: 'Up to `count` questions, answers masked',
      content: { 'application/json': { schema: resolver(getQuestionAdaptiveResponseSchema) } },
    },
    400: { description: 'subjectId missing, a malformed id or type list, or a count beyond 50' },
    401: { description: 'No valid identity' },
  },
});

const getDoc = describeRoute({
  summary: 'Read one question, with its links and sub-questions',
  description: `${READ_OPEN} The answer key is in this response -- see AGENTS.md, where that is recorded as a known, accepted consequence of the reads here being open.`,
  tags: ['question'],
  responses: {
    200: {
      description: 'The question, its exam, tag and concept ids, and its children',
      content: { 'application/json': { schema: resolver(getQuestionByIdResponseSchema) } },
    },
    404: { description: 'No such question' },
  },
});

const createDoc = describeRoute({
  summary: 'Create a batch of questions',
  description:
    'Admin only. One batch shares a subject and an exam, and commits or fails as a whole -- this route runs inside the transaction middleware, so a rejection on question N rolls back 0..N-1. Questions are created **disabled**: enabling them is PUT /{id}/enabled.',
  tags: ['question'],
  responses: {
    201: {
      description: 'One array per submitted question, each with its children after it',
      content: { 'application/json': { schema: resolver(postQuestionResponseSchema) } },
    },
    400: {
      description:
        'A malformed body, an img-placeholder left in the content, CLOZE blanks that do not match the answer, an exam not linked to the subject, or a tag or concept belonging to another subject',
    },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such subject' },
  },
});

const figureDoc = describeRoute({
  summary: 'Store one figure cropped out of a paper',
  description:
    "Admin only. Returns the URL to put in the question's HTML in place of an img-placeholder-N. Nothing is written to the database, so a figure uploaded for a question that is then abandoned is an orphaned object rather than a broken row.",
  tags: ['question'],
  responses: {
    200: {
      description: 'The stored URL',
      content: { 'application/json': { schema: resolver(postQuestionFigureResponseSchema) } },
    },
    400: { description: 'An unsupported mimeType, or data that is not base64 or is oversize' },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
  },
});

const promptDoc = describeRoute({
  summary: 'The prompt POST /image would have sent',
  description:
    "Behind requireAdmin -- every method, not the group's adminAuth, which would let this GET through: it returns the subject's whole concept list and the full instruction text. A manual escape hatch for when the model quota is gone: paste both halves into a chat GUI with the screenshot, and the JSON that comes back drops into the same preview box the automatic path fills.",
  tags: ['question'],
  responses: {
    200: {
      description: 'The two halves of the prompt, unjoined',
      content: {
        'application/json': { schema: resolver(getQuestionImagePromptResponseSchema) },
      },
    },
    400: { description: 'subjectId missing, or an imageCount out of range' },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such subject, or it has no concepts to assign questions to' },
  },
});

const imageDoc = describeRoute({
  summary: 'Draft questions from a screenshot',
  description:
    "Admin only, and **nothing is written** -- which is why it answers 200 with no ids: the same screenshot can be re-run as many times as it takes to get a usable draft, and a human reviews and edits the result before POSTing it to /api/question. An array of any length: one screenshot may hold several questions, several crops may hold one, and a 題組 plus its children is a single element either way.",
  tags: ['question'],
  responses: {
    200: {
      description: 'The draft, shaped for POST /api/question',
      content: { 'application/json': { schema: resolver(postQuestionImageResponseSchema) } },
    },
    400: { description: 'No images, or one that is not base64 or is oversize' },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such subject, or it has no concepts to assign questions to' },
    502: {
      description:
        'The model answered with something that is not JSON (AI_INVALID_JSON) or does not match the expected question shape (AI_INVALID_SHAPE)',
    },
  },
});

const updateDoc = describeRoute({
  summary: 'Update one question',
  description:
    "Admin only. Scalar fields plus the exam. `subjectId` is deliberately not editable: tag and concept links are validated against it, and changing it would orphan them silently. Those links have their own endpoints, and so does `enabled`.",
  tags: ['question'],
  responses: {
    200: {
      description: 'The question as saved',
      content: { 'application/json': { schema: resolver(questionRowSchema) } },
    },
    400: {
      description:
        'A malformed body, an img-placeholder left in the content, CLOZE blanks that do not match the answer, or an exam not linked to the subject',
    },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such question' },
  },
});

const updateChildDoc = describeRoute({
  summary: "Update one sub-question of a 題組",
  description:
    "Admin only, and the only way to edit a child: `PUT /:id` refuses one. The body is the same shape creation takes for a child, so the admin form round-trips it. No exam and no tags -- a child has neither -- and `conceptIds` replaces the child's own links while only ever *adding* to its parent's: see the handler on why a removal there is the parent's own endpoint to make.",
  tags: ['question'],
  responses: {
    200: {
      description: 'The sub-question as saved',
      content: { 'application/json': { schema: resolver(questionRowSchema) } },
    },
    400: {
      description:
        'A malformed body, an img-placeholder left in the content, or a concept outside the subject',
    },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such question, or it is not a child of that one' },
  },
});

const deleteDoc = describeRoute({
  summary: 'Delete one question',
  description:
    "Admin only. A 題組's children, and every link row pointing at it, go with it.",
  tags: ['question'],
  responses: {
    204: { description: 'Deleted' },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such question' },
  },
});

const getTagDoc = describeRoute({
  summary: "One question's tags",
  description: `${READ_OPEN} Ids alone: the names come from GET /api/tag.`,
  tags: ['question'],
  responses: {
    200: {
      description: 'The tag ids',
      content: { 'application/json': { schema: resolver(questionTagResponseSchema) } },
    },
    404: { description: 'No such question' },
  },
});

const enabledDoc = describeRoute({
  summary: 'Enable or disable one question',
  description:
    'Admin only. Its own endpoint rather than a field on PUT /{id}, because the admin list toggles this on a row without having the rest of the question loaded to send back.',
  tags: ['question'],
  responses: {
    200: {
      description: 'The id and its new state',
      content: { 'application/json': { schema: resolver(putQuestionEnabledResponseSchema) } },
    },
    400: { description: 'enabled missing or not a boolean' },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such question' },
  },
});

const putTagDoc = describeRoute({
  summary: "Replace one question's tags",
  description:
    'Admin only. A full-set replace, and every tag has to belong to the question own subject.',
  tags: ['question'],
  responses: {
    200: {
      description: 'The tag ids as saved',
      content: { 'application/json': { schema: resolver(questionTagResponseSchema) } },
    },
    400: { description: 'A malformed body, or a tag belonging to another subject' },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such question' },
  },
});

const getConceptDoc = describeRoute({
  summary: "One question's concepts",
  description: `${READ_OPEN} Ids alone: the names come from GET /api/concept.`,
  tags: ['question'],
  responses: {
    200: {
      description: 'The concept ids',
      content: { 'application/json': { schema: resolver(questionConceptResponseSchema) } },
    },
    404: { description: 'No such question' },
  },
});

const putConceptDoc = describeRoute({
  summary: "Replace one question's concepts",
  description:
    "Admin only. A full-set replace, at least one id, and every concept has to belong to the question own subject. Each concept's `numberOfQuestions` is adjusted as links are added and removed.",
  tags: ['question'],
  responses: {
    200: {
      description: 'The concept ids as saved',
      content: { 'application/json': { schema: resolver(questionConceptResponseSchema) } },
    },
    400: { description: 'An empty list, or a concept belonging to another subject' },
    401: { description: 'No valid identity' },
    403: { description: 'Not an admin' },
    404: { description: 'No such question' },
  },
});

export const question = new Hono<UserEnv>()
  .get('/', listDoc, zValidator('query', questionListQuerySchema), async (c) => {
    const { limit, offset, sort, order, categoryId, subjectId, examId, conceptId, tagId } =
      c.req.valid('query');
    console.log(
      `GET /api/question limit=${limit} offset=${offset} sort=${sort} order=${order}` +
        ` categoryId=${categoryId ?? ''} subjectId=${subjectId ?? ''} examId=${examId ?? ''}` +
        ` conceptId=${conceptId ?? ''} tagId=${tagId ?? ''}`
    );
    const db = c.get('db');

    // Only top-level questions -- a GROUP question's children have no
    // independent meaning without their parent, so they're never listed
    // as their own rows here (childCount below is how the admin sees
    // there's more to a GROUP question than what's shown).
    const conditions = [isNull(questionTable.parentId)];

    // EXISTS rather than a join, so a question linked to several rows of a
    // link table still produces exactly one row and the pagination count
    // stays honest. Unlike /count, which materialises matching question
    // ids in JS, this stays a single statement -- the list is paginated and
    // pulling every matching id back just to send 10 of them would get
    // worse as the catalogue grows.
    if (categoryId !== undefined)
      conditions.push(
        exists(
          db
            .select({ one: sql`1` })
            .from(subjectCategoryTable)
            .where(
              and(
                eq(subjectCategoryTable.subjectId, questionTable.subjectId),
                eq(subjectCategoryTable.categoryId, categoryId)
              )
            )
        )
      );
    if (subjectId !== undefined) conditions.push(eq(questionTable.subjectId, subjectId));
    if (examId !== undefined)
      conditions.push(
        exists(
          db
            .select({ one: sql`1` })
            .from(questionExamTable)
            .where(
              and(
                eq(questionExamTable.questionId, questionTable.id),
                eq(questionExamTable.examId, examId)
              )
            )
        )
      );
    if (conceptId !== undefined)
      conditions.push(
        exists(
          db
            .select({ one: sql`1` })
            .from(questionConceptTable)
            .where(
              and(
                eq(questionConceptTable.questionId, questionTable.id),
                eq(questionConceptTable.conceptId, conceptId)
              )
            )
        )
      );
    if (tagId !== undefined)
      conditions.push(
        exists(
          db
            .select({ one: sql`1` })
            .from(questionTagTable)
            .where(
              and(
                eq(questionTagTable.questionId, questionTable.id),
                eq(questionTagTable.tagId, tagId)
              )
            )
        )
      );
    const where = and(...conditions);

    const [{ total }] = await db
      .select({ total: count() })
      .from(questionTable)
      .where(where);
    const sortColumn = QUESTION_SORT_COLUMNS[sort];
    const data = await db
      .select({
        id: questionTable.id,
        subjectId: questionTable.subjectId,
        subject: subjectTable.name,
        type: questionTable.type,
        content: questionTable.content,
        options: questionTable.options,
        answer: questionTable.answer,
        difficulty: questionTable.difficulty,
        isGroup: questionTable.isGroup,
        enabled: questionTable.enabled,
        childCount: sql<number>`(
          SELECT COUNT(*) FROM question c WHERE c.parent_id = question.id
        )`,
      })
      .from(questionTable)
      .innerJoin(subjectTable, eq(subjectTable.id, questionTable.subjectId))
      .where(where)
      .orderBy(order === 'desc' ? desc(sortColumn) : asc(sortColumn))
      .limit(limit)
      .offset(offset);

    // The subject's categories, read for this page's subjects rather than
    // joined into the query above: subject-to-category is many-to-many, so
    // a join would either multiply the rows or force a GROUP BY onto a
    // query whose pagination, sorting and COUNT are already settled. A
    // subject usually sits in one category, but the column is an array
    // because nothing stops it from sitting in several.
    const subjectIds = [...new Set(data.map((row) => row.subjectId))];
    const categoryLinks =
      subjectIds.length === 0
        ? []
        : await db
            .select({
              subjectId: subjectCategoryTable.subjectId,
              name: categoryTable.name,
            })
            .from(subjectCategoryTable)
            .innerJoin(categoryTable, eq(categoryTable.id, subjectCategoryTable.categoryId))
            .where(inArray(subjectCategoryTable.subjectId, subjectIds))
            .orderBy(asc(categoryTable.name));
    const categoriesBySubject = new Map<number, string[]>();
    for (const link of categoryLinks) {
      const list = categoriesBySubject.get(link.subjectId) ?? [];
      list.push(link.name);
      categoriesBySubject.set(link.subjectId, list);
    }

    return c.json({
      data: data.map((row) => ({
        ...row,
        categories: categoriesBySubject.get(row.subjectId) ?? [],
      })),
      paginate: genPagination(total, limit, offset),
    } satisfies z.infer<typeof getQuestionListResponseSchema>);
  })
  .get('/count', countDoc, zValidator('query', questionCountQuerySchema), async (c) => {
    const { subjectId, examIds, conceptIds, tagIds, types } = c.req.valid('query');
    console.log(
      `GET /api/question/count subjectId=${subjectId} examIds=${examIds ?? ''} conceptIds=${conceptIds ?? ''} tagIds=${tagIds ?? ''} types=${types ?? ''}`
    );
    const db = c.get('db');

    // Same shape as GET / -- top-level questions only -- plus the enabled
    // gate, because this number is what the practice page shows as "how
    // many questions are available"; counting questions /adaptive would
    // then refuse to serve would make it lie.
    const conditions = [
      isNull(questionTable.parentId),
      eq(questionTable.enabled, true),
      eq(questionTable.subjectId, subjectId),
    ];

    // The 題型 filter needs none of the link-table work below: type is a
    // column on the row being counted, so it goes straight into the WHERE.
    const typeList = parseTypeList(types);
    if (typeList.length > 0) conditions.push(inArray(questionTable.type, typeList));

    // Each filter is resolved to a question-id set first (rather than
    // joining the link tables directly), so a question matching multiple
    // exams/concepts/tags in the filter list is still only counted once.
    const examIdList = parseIdList(examIds);
    if (examIdList.length > 0) {
      const links = await db
        .select({ questionId: questionExamTable.questionId })
        .from(questionExamTable)
        .where(inArray(questionExamTable.examId, examIdList));
      conditions.push(inArray(questionTable.id, links.map((l) => l.questionId)));
    }

    const conceptIdList = parseIdList(conceptIds);
    if (conceptIdList.length > 0) {
      const links = await db
        .select({ questionId: questionConceptTable.questionId })
        .from(questionConceptTable)
        .where(inArray(questionConceptTable.conceptId, conceptIdList));
      conditions.push(inArray(questionTable.id, links.map((l) => l.questionId)));
    }

    const tagIdList = parseIdList(tagIds);
    if (tagIdList.length > 0) {
      const links = await db
        .select({ questionId: questionTagTable.questionId })
        .from(questionTagTable)
        .where(inArray(questionTagTable.tagId, tagIdList));
      conditions.push(inArray(questionTable.id, links.map((l) => l.questionId)));
    }

    const [{ total }] = await db
      .select({ total: count() })
      .from(questionTable)
      .where(and(...conditions));

    return c.json({ total } satisfies z.infer<typeof getQuestionCountResponseSchema>);
  })
  .get('/adaptive', adaptiveDoc, zValidator('query', questionAdaptiveQuerySchema), async (c) => {
    const { subjectId, examIds, conceptIds, tagIds, types, count: requiredCount } = c.req.valid('query');
    console.log(
      `GET /api/question/adaptive subjectId=${subjectId} examIds=${examIds ?? ''} conceptIds=${conceptIds ?? ''} tagIds=${tagIds ?? ''} types=${types ?? ''} count=${requiredCount}`
    );
    const db = c.get('db');
    const user = c.get('user');

    // Candidate concepts and their question counts. Explicit conceptIds
    // are honored even if a concept currently has zero questions (the
    // caller asked for it specifically); the auto-selected "every
    // concept in the subject" fallback skips empty ones, since including
    // them would only dilute every other concept's weightedTake below
    // for no benefit.
    const conceptWeights = new Map<number, number>();
    const conceptIdList = parseIdList(conceptIds);
    if (conceptIdList.length > 0) {
      const conceptIdsSet = [...new Set(conceptIdList)];
      const concepts = await db
        .select({
          id: conceptTable.id,
          numberOfQuestions: conceptTable.numberOfQuestions,
          subjectId: conceptGroupTable.subjectId,
        })
        .from(conceptTable)
        .innerJoin(conceptGroupTable, eq(conceptGroupTable.id, conceptTable.conceptGroupId))
        .where(inArray(conceptTable.id, conceptIdsSet));
      if (concepts.length !== conceptIdsSet.length)
        throw new BadRequestError('some concepts do not exist');
      for (const concept of concepts) {
        if (concept.subjectId !== subjectId)
          throw new BadRequestError('concept does not belong to the specified subject');
        conceptWeights.set(concept.id, concept.numberOfQuestions);
      }
    } else {
      const concepts = await db
        .select({ id: conceptTable.id, numberOfQuestions: conceptTable.numberOfQuestions })
        .from(conceptTable)
        .innerJoin(conceptGroupTable, eq(conceptGroupTable.id, conceptTable.conceptGroupId))
        .where(eq(conceptGroupTable.subjectId, subjectId));
      for (const concept of concepts)
        if (concept.numberOfQuestions > 0) conceptWeights.set(concept.id, concept.numberOfQuestions);
    }

    const totalQuestions = [...conceptWeights.values()].reduce((a, b) => a + b, 0);

    // The exam/tag/type filters, resolved to question-id sets once. Needed
    // in two places below -- the pending-reply match and the per-concept
    // candidate pools -- which is why they are built up here rather than
    // next to the first of those.
    let examQuestionIds: Set<number> | null = null;
    const examIdList = parseIdList(examIds);
    if (examIdList.length > 0) {
      const rows = await db
        .select({ questionId: questionExamTable.questionId })
        .from(questionExamTable)
        .where(inArray(questionExamTable.examId, examIdList));
      examQuestionIds = new Set(rows.map((r) => r.questionId));
    }
    let tagQuestionIds: Set<number> | null = null;
    const tagIdList = parseIdList(tagIds);
    if (tagIdList.length > 0) {
      const rows = await db
        .select({ questionId: questionTagTable.questionId })
        .from(questionTagTable)
        .where(inArray(questionTagTable.tagId, tagIdList));
      tagQuestionIds = new Set(rows.map((r) => r.questionId));
    }
    // The 題型 filter needs no id set at all: type is a column on the row
    // being served, so it goes straight into the candidate queries' WHERE
    // and into the pool-size count, the same way /count uses it. It used
    // to be materialized like the two above -- every top-level row of the
    // subject matching the types -- because the pending-reply match and
    // the pool sizes both worked off ids. The pending match reads each
    // pending row's own `type` now (selected with it below), and the pool
    // sizes are counted in SQL, so neither needs the set. That fetch was
    // proportional to the whole subject on every typed request, and a
    // type filter is coarse enough to match most of it.
    const typeList = parseTypeList(types);
    const typeCondition = typeList.length > 0 ? inArray(questionTable.type, typeList) : undefined;

    // Pending replies: questions already served to this user for this
    // subject that they haven't answered yet -- re-serving them fresh
    // would let a slow client end up with the "same" practice set
    // returning different questions each time it's fetched. Scoped to
    // subjectId at the query level via the join below, unlike the
    // legacy version, which fetched every pending reply for the user
    // across every subject and relied on the concept-membership check
    // further down to filter out the unrelated ones after the fact.
    const pendingReplies = await db
      .select({ questionId: pendingReplyTable.questionId, type: questionTable.type })
      .from(pendingReplyTable)
      .innerJoin(questionTable, eq(questionTable.id, pendingReplyTable.questionId))
      .where(and(eq(pendingReplyTable.userId, user.id), eq(questionTable.subjectId, subjectId)))
      .orderBy(desc(pendingReplyTable.createdAt));
    const pendingQuestionIds = new Set(pendingReplies.map((p) => p.questionId));

    const matchedPendingIds: number[] = [];
    if (pendingReplies.length > 0) {
      const conceptLinks = await db
        .select({ questionId: questionConceptTable.questionId, conceptId: questionConceptTable.conceptId })
        .from(questionConceptTable)
        .where(inArray(questionConceptTable.questionId, [...pendingQuestionIds]));
      const conceptsByQuestion = new Map<number, number[]>();
      for (const link of conceptLinks) {
        const list = conceptsByQuestion.get(link.questionId) ?? [];
        list.push(link.conceptId);
        conceptsByQuestion.set(link.questionId, list);
      }
      for (const pending of pendingReplies) {
        // A pending question still has to satisfy the filters this request
        // asked for. Without this, a session abandoned halfway through one
        // exam hands its leftovers to the next session even when that one
        // picked a different exam -- the user filters to 試卷 A and is
        // served a 試卷 B question, and because it counts against `count`
        // they get one fewer 試卷 A question too. The leftover stays
        // pending (it is still in pendingQuestionIds, so it is also kept
        // out of the candidate pool) and is picked up again the next time
        // the user practices somewhere it does belong.
        if (examQuestionIds && !examQuestionIds.has(pending.questionId)) continue;
        if (tagQuestionIds && !tagQuestionIds.has(pending.questionId)) continue;
        if (typeList.length > 0 && !typeList.includes(pending.type)) continue;
        const questionConcepts = conceptsByQuestion.get(pending.questionId) ?? [];
        if (questionConcepts.some((cid) => conceptWeights.has(cid)))
          matchedPendingIds.push(pending.questionId);
      }
    }

    const selectedIds: number[] = matchedPendingIds.slice(0, requiredCount);

    if (selectedIds.length < requiredCount && totalQuestions > 0) {
      // Recently-answered questions (last 7 days) are deprioritized, not
      // excluded outright -- only used to top up the response if there
      // aren't enough fresh candidates.
      const sevenDaysAgo = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000);
      const recentReplies = await db
        .select({ questionId: replyTable.questionId, parentId: replyTable.parentId })
        .from(replyTable)
        .where(
          and(
            eq(replyTable.subjectId, subjectId),
            eq(replyTable.userId, user.id),
            gt(replyTable.createdAt, sevenDaysAgo)
          )
        );
      // A reply to a GROUP question's child is recorded against the
      // child's own id, with parentId pointing back at the group -- roll
      // it up to the group id here since that's the unit adaptive
      // selection actually serves.
      const recentQuestionIds = new Set(recentReplies.map((r) => r.parentId ?? r.questionId));

      const baseCandidateTake = conceptWeights.size * (5 + Math.ceil(recentQuestionIds.size / 2));

      // Batched once across every candidate concept instead of one query
      // per concept (the legacy version re-ran an equivalent lookup inside
      // its per-concept loop even though neither depends on which concept
      // is being scored).
      const conceptIdsList = [...conceptWeights.keys()];
      const masteryRows = await db
        .select({ conceptId: userConceptStatTable.conceptId, mastery: userConceptStatTable.mastery })
        .from(userConceptStatTable)
        .where(
          and(eq(userConceptStatTable.userId, user.id), inArray(userConceptStatTable.conceptId, conceptIdsList))
        );
      // MASTERY_PRIOR, not 0, for a concept with no row (or a row whose
      // mastery column is NULL): the prior *is* what the model believes
      // about an unpractised concept, and reading 0 here contradicted
      // the writer -- answering the first question wrong stores ~1.67,
      // so a wrong answer would have moved the sampling window *up*,
      // from 0 to 1.67. See src/lib/mastery.ts.
      //
      // MASTERY_PRIOR is a starting point, not a floor: shrinkage pulls
      // toward it only while the evidence is thin, so a user who keeps
      // getting a concept wrong falls straight through it (10/(n+5) --
      // 1.0 by the 5th attempt, 0.4 by the 20th, no lower bound). The
      // old formula was the one with a floor; its 0.2 * exposure term
      // propped an all-wrong user up at 2.0 from n=20 on and only ever
      // rose. The two cross at n ~ 4-5.
      //
      // What does change, decided 2026-12-10: a new user's window opens
      // at 2.0, so their first questions come from `adjusted_difficulty
      // <= 2` descending instead of from the ascending branch starting
      // at difficulty 1. Entry questions move from "the easiest in the
      // bank" to "around difficulty 2", which is what PRIOR = 2 means.
      // The easiest questions stay reachable -- by users who have shown
      // they need them rather than by every newcomer.
      const masteryByConcept = new Map(masteryRows.map((r) => [r.conceptId, r.mastery ?? MASTERY_PRIOR]));
      // The filters that apply to a candidate row, shared by the pool
      // count here and the two candidate queries below so the share and
      // the LIMIT can never be computed over different sets.
      const servableConditions = [
        isNull(questionTable.parentId),
        // The review gate. Applied to the candidate queries rather than
        // to the final selection so a disabled question never displaces
        // an enabled one it would have outranked on difficulty. A
        // filtered request's pool count below gets it too; the unfiltered
        // path reads a counter that predates the column, as noted there.
        eq(questionTable.enabled, true),
        eq(questionTable.subjectId, subjectId),
        ...(typeCondition ? [typeCondition] : []),
        ...(examQuestionIds ? [inArray(questionTable.id, [...examQuestionIds])] : []),
        ...(tagQuestionIds ? [inArray(questionTable.id, [...tagQuestionIds])] : []),
      ];

      // Each candidate concept's pool size after the filters. This is
      // what weightedTake shares out below, and it replaces a fetch of
      // every question_concept row belonging to every candidate concept
      // -- which, with no filters, was the whole subject's links on every
      // request. That fetch was the only part of this handler whose cost
      // grew with the question bank rather than with the request: the
      // per-concept LIMITs below bound their own results, but they were
      // given `id IN (<the concept's whole id list>)` to do it, so the
      // list had to be shipped out and back on every practice tap. The
      // membership test is a join now (see the two queries below;
      // question_concept's PK is (question_id, concept_id), so it is a
      // point lookup per row).
      //
      // Unfiltered, the sizes need no query at all: conceptWeights
      // already holds concept.number_of_questions, which is maintained as
      // exactly this -- the count of *servable* rows naming the concept,
      // incremented once per top-level question and deliberately not for
      // a 題組's children (see createOneQuestion, whose comment says why:
      // "counting the children would inflate that concept's share of the
      // candidate pool by the size of the group"). The old
      // `allowedIds.length` counted those children, so it was doing the
      // thing that comment exists to prevent. Reading the counter instead
      // of the links also loses nothing a filtered request needs, because
      // a filtered request still counts for itself.
      //
      // Counting in SQL for every request was the obvious alternative and
      // is slower than what it replaces: measured on a 6,000-question
      // subject, the aggregate costs ~8-10ms (it has to touch every row
      // to test enabled/parent_id) against ~0.9ms for the index scan it
      // would replace. So it runs only when a filter makes it necessary,
      // where the filter's id set is what keeps it cheap.
      //
      // The one thing the counter does not know is `enabled`. A concept
      // whose questions are mostly unreviewed therefore claims a larger
      // share than it can supply, and the surplus is wasted LIMIT -- the
      // candidate queries still refuse a disabled row, so the only cost
      // is that this concept's neighbours were sized against an inflated
      // total. Questions are created enabled, so this is the exception
      // rather than the rule; a filtered request gets the exact count.
      const hasFilter = typeCondition !== undefined || examQuestionIds !== null || tagQuestionIds !== null;
      const poolSizeByConcept = new Map<number, number>();
      if (hasFilter) {
        const poolRows = await db
          .select({ conceptId: questionConceptTable.conceptId, total: count() })
          .from(questionConceptTable)
          .innerJoin(questionTable, eq(questionTable.id, questionConceptTable.questionId))
          .where(and(inArray(questionConceptTable.conceptId, conceptIdsList), ...servableConditions))
          .groupBy(questionConceptTable.conceptId);
        for (const row of poolRows) if (row.total > 0) poolSizeByConcept.set(row.conceptId, row.total);
      } else {
        // Skipping the empty ones is what the old empty-allowedIds
        // `continue` did: a concept the caller named explicitly but which
        // holds nothing would otherwise take max(1, 0) = 1 and spend two
        // queries finding out.
        for (const [conceptId, total] of conceptWeights) if (total > 0) poolSizeByConcept.set(conceptId, total);
      }

      const candidateIds = new Set<number>();
      const recentCandidateIds = new Set<number>();

      // weightedTake needs the *filtered* sizes, not conceptWeights'.
      // conceptWeights holds each concept's question count across the
      // whole subject, which ignores the filters entirely: with 試卷 A
      // holding 3 questions, all in a concept that owns 3 of the
      // subject's 203, the share came out at 3/203 and weightedTake at
      // ceil(10 * 0.0148) = 1, so the LIMIT below pulled one of the
      // three. The user picked a paper with three questions on it, asked
      // for five, and got one.
      //
      // Sharing out the filtered pool instead gives that concept 3/3 and
      // a take of 10, so all three are candidates. Unfiltered requests
      // are barely affected: with no filters the filtered pool is the
      // whole servable pool, so every share is what it was apart from
      // the correction noted on poolRows above.
      //
      let filteredTotal = 0;
      for (const total of poolSizeByConcept.values()) filteredTotal += total;

      // The two per-direction queries below (adjustedDifficulty <=
      // mastery vs > mastery) still run once per concept -- the concept
      // joined to, the mastery compared against and the LIMIT all vary
      // per concept, so unlike the count above there's no way to batch
      // these into one query without a per-partition LIMIT, which MySQL
      // doesn't support. What each one costs no longer depends on the
      // size of the bank, only on its own LIMIT.
      for (const [conceptId, poolSize] of poolSizeByConcept) {
        const mastery = masteryByConcept.get(conceptId) ?? MASTERY_PRIOR;
        // This concept's share of the filtered candidate pool, scaled by
        // baseCandidateTake. (The legacy version's equivalent line was
        // `baseCandidateTake * (conceptIds.get(conceptId) ?? 1 /
        // totalQuestions)` -- since .get(conceptId) is always defined for
        // a key drawn from the same map, the `?? 1 / totalQuestions`
        // branch could never run, so it multiplied by the concept's raw,
        // un-normalized question count instead of its fraction.)
        // filteredTotal is non-zero whenever this loop runs at all, since
        // only concepts with a non-empty pool are in the map.
        const weightedTake = Math.max(1, Math.ceil(baseCandidateTake * (poolSize / filteredTotal)));

        // "Belongs to this concept" is the join, not an id list. The ON
        // is question_concept's full primary key, so it costs one lookup
        // per row the difficulty index walks.
        const conceptJoin = and(
          eq(questionConceptTable.questionId, questionTable.id),
          eq(questionConceptTable.conceptId, conceptId)
        );
        const lessRows = await db
          .select({ id: questionTable.id })
          .from(questionTable)
          .innerJoin(questionConceptTable, conceptJoin)
          .where(and(...servableConditions, lte(questionTable.adjustedDifficulty, mastery)))
          .orderBy(desc(questionTable.adjustedDifficulty))
          .limit(weightedTake);
        const greaterRows = await db
          .select({ id: questionTable.id })
          .from(questionTable)
          .innerJoin(questionConceptTable, conceptJoin)
          .where(and(...servableConditions, gt(questionTable.adjustedDifficulty, mastery)))
          .orderBy(asc(questionTable.adjustedDifficulty))
          .limit(weightedTake);

        for (const { id } of [...lessRows, ...greaterRows]) {
          if (pendingQuestionIds.has(id)) continue;
          if (recentQuestionIds.has(id)) recentCandidateIds.add(id);
          else candidateIds.add(id);
        }
      }

      const candidatePool = [...candidateIds];
      const recentPool = [...recentCandidateIds];
      while (selectedIds.length < requiredCount && candidatePool.length > 0)
        selectedIds.push(pickRandom(candidatePool));
      while (selectedIds.length < requiredCount && recentPool.length > 0)
        selectedIds.push(pickRandom(recentPool));
    }

    // Mark every newly-chosen question as pending so a second fetch
    // before the reply lands doesn't hand out a different question for
    // work already in flight (the matched-pending ones are already
    // marked, from a previous call).
    const newPendingIds = selectedIds.filter((id) => !pendingQuestionIds.has(id));
    if (newPendingIds.length > 0) {
      const now = new Date();
      await db
        .insert(pendingReplyTable)
        .values(newPendingIds.map((questionId) => ({ questionId, userId: user.id, createdAt: now, updatedAt: now })));
    }

    // The user hasn't answered these yet -- unlike /reply's history view
    // and /wrongQuestion's review view (both look back at *already*
    // answered questions), the real answer must never reach the client
    // here. Masking rather than nulling it out preserves what the
    // frontend actually depends on -- truthiness (whether to render an
    // answer input at all) and, for FILL questions, the blank count via
    // answer.length -- without leaking the content.
    const maskAnswer = (answer: string | null) => (answer === null ? null : '•'.repeat(answer.length));
    const dtoById = await buildQuestionDtos(db, selectedIds);
    return c.json(
      selectedIds.map((id) => {
        const dto = dtoById.get(id)!;
        return {
          ...dto,
          answer: maskAnswer(dto.answer),
          children: dto.children.map((child) => ({ ...child, answer: maskAnswer(child.answer) })),
        };
      }) satisfies z.infer<typeof getQuestionAdaptiveResponseSchema>
    );
  })
  .get('/:id', getDoc, async (c) => {
    const id = Number(c.req.param('id'));
    console.log(`GET /api/question/${id}`);
    const db = c.get('db');

    const [found] = await db.select().from(questionTable).where(eq(questionTable.id, id));
    if (found === undefined) throw new NotFoundError(`question ${id} not found`);

    const [examLink] = await db
      .select({ examId: questionExamTable.examId })
      .from(questionExamTable)
      .where(eq(questionExamTable.questionId, id));
    const tagLinks = await db
      .select({ tagId: questionTagTable.tagId })
      .from(questionTagTable)
      .where(eq(questionTagTable.questionId, id));
    const conceptLinks = await db
      .select({ conceptId: questionConceptTable.conceptId })
      .from(questionConceptTable)
      .where(eq(questionConceptTable.questionId, id));

    // A 題組's sub-questions, so the admin preview can show what a user
    // is actually given rather than just the parent's stem. Empty for a
    // standalone question. Children carry no exam or tag links of their
    // own -- those live on the parent -- but they do carry concepts,
    // hydrated just below.
    const children = await db
      .select({
        id: questionTable.id,
        type: questionTable.type,
        sortOrder: questionTable.sortOrder,
        content: questionTable.content,
        options: questionTable.options,
        answer: questionTable.answer,
        // Both: adjustedDifficulty is what every reader shows, and what
        // adaptive selection matches against, while difficulty is the
        // prior it was seeded from and is still weighted into the
        // recomputation on each reply (see reply.ts).
        difficulty: questionTable.difficulty,
        adjustedDifficulty: questionTable.adjustedDifficulty,
      })
      .from(questionTable)
      .where(eq(questionTable.parentId, id))
      .orderBy(asc(questionTable.sortOrder), asc(questionTable.id));

    // Named objects rather than the bare ids this route uses for the
    // parent: children share questionDetailChildSchema with /adaptive and
    // /reply, and that shape carries the names so a reader does not have
    // to resolve them.
    const childConceptLinks =
      children.length === 0
        ? []
        : await db
            .select({
              questionId: questionConceptTable.questionId,
              id: conceptTable.id,
              name: conceptTable.name,
              conceptGroupId: conceptGroupTable.id,
              conceptGroupName: conceptGroupTable.name,
            })
            .from(questionConceptTable)
            .innerJoin(conceptTable, eq(conceptTable.id, questionConceptTable.conceptId))
            .innerJoin(conceptGroupTable, eq(conceptGroupTable.id, conceptTable.conceptGroupId))
            .where(
              inArray(
                questionConceptTable.questionId,
                children.map((child) => child.id)
              )
            );
    const childConceptsById = new Map<number, QuestionDetailChildDto['concept']>();
    for (const link of childConceptLinks) {
      const list = childConceptsById.get(link.questionId) ?? [];
      list.push({
        id: link.id,
        name: link.name,
        conceptGroup: { id: link.conceptGroupId, name: link.conceptGroupName },
      });
      childConceptsById.set(link.questionId, list);
    }

    return c.json({
      ...toQuestionRowDto(found),
      examId: examLink?.examId ?? null,
      tagIds: tagLinks.map((l) => l.tagId),
      conceptIds: conceptLinks.map((l) => l.conceptId),
      children: children.map((child) => ({
        ...child,
        concept: childConceptsById.get(child.id) ?? [],
      })),
    } satisfies z.infer<typeof getQuestionByIdResponseSchema>);
  })
  .post('/', createDoc, zValidator('json', questionBodySchema), async (c) => {
    const data = c.req.valid('json');
    console.log(
      `POST /api/question subjectId=${data.subjectId} examId=${data.examId} count=${data.questions.length}`
    );
    const db = c.get('db');

    const [subject] = await db
      .select()
      .from(subjectTable)
      .where(eq(subjectTable.id, data.subjectId));
    if (subject === undefined)
      throw new NotFoundError(`subject ${data.subjectId} not found`);

    await validateExamForSubject(db, data.subjectId, data.examId);

    data.questions.forEach((item, i) => {
      assertNoImagePlaceholder(item.content, `questions[${i}].content`);
      assertClozeBlanksMatchAnswer(item.type, item.content, item.answer, `questions[${i}]`);
      item.childQuestions?.forEach((child, j) =>
        assertNoImagePlaceholder(child.content, `questions[${i}].childQuestions[${j}].content`)
      );
    });

    // Sequential, not Promise.all -- each question's numberOfQuestions
    // increment and insert needs to see the previous one's effects (and
    // parallel writes inside one transaction would just serialize on the
    // connection anyway), so there's no concurrency to gain here.
    const results = [];
    for (const item of data.questions)
      results.push(
        await createOneQuestion(db, data.subjectId, data.examId, item)
      );

    // Arms the Facebook auto-post polling rule (it disarms itself once it
    // runs out of unposted questions) -- once per batch rather than once
    // per question, since re-enabling an already-enabled rule is a no-op
    // anyway.
    await enableFacebookEventBridge();

    return c.json(
      results.map((rows) => rows.map(toQuestionRowDto)) satisfies z.infer<
        typeof postQuestionResponseSchema
      >,
      201
    );
  })
  // Stores one figure and returns the URL to put in the question's HTML,
  // replacing an img-placeholder-N the extraction left behind. The admin
  // crops the diagram out of the paper themselves, which is both more
  // accurate than asking the model for bounding boxes and consistent with
  // the rest of this flow: the AI drafts, a human finishes.
  //
  // Nothing is written to the database -- the URL only becomes part of a
  // question when the admin submits the reviewed JSON to POST / above, so
  // a figure uploaded for a question that is then abandoned is just an
  // orphaned object, not a broken row.
  //
  // Gated by the group's adminAuth, which does cover POST.
  .post('/image/figure', figureDoc, zValidator('json', questionFigureBodySchema), async (c) => {
    const { mimeType, data } = c.req.valid('json');
    const buffer = Buffer.from(data, 'base64');
    console.log(`POST /api/question/image/figure mimeType=${mimeType} bytes=${buffer.length}`);

    // Under questions/, not a sibling prefix, because the bucket policy
    // grants public s3:GetObject on questions/* and nothing else -- a
    // figure stored outside it uploads fine and then answers 403 to every
    // browser, showing up as a broken image with no error anywhere.
    //
    // The nested figures/ still separates these from the transient
    // Facebook renders, which sit directly at questions/<uuid>.png and are
    // deleted once posted. facebookPoster deletes by exact key, so these
    // are safe today; a future blanket cleanup over questions/ would have
    // to exclude this sub-prefix.
    const key = `questions/figures/${randomUUID()}.${FIGURE_EXTENSIONS[mimeType]}`;
    const { url } = await uploadToS3(buffer, mimeType, key);

    return c.json({ url } satisfies z.infer<typeof postQuestionFigureResponseSchema>);
  })
  // Manual escape hatch for when the Gemini quota is gone: hands back the
  // exact prompt POST /image would have sent, to paste into a chat GUI
  // along with the screenshot. The JSON that comes back drops into the
  // same preview box the automatic path fills, so the review step is
  // unchanged -- only who calls the model differs.
  //
  // GET with nothing written, so it is safe to call repeatedly while
  // fiddling with the note. Gated by requireAdmin in app.ts rather than
  // the group's adminAuth, which lets GETs through: this returns the
  // subject's whole concept list and the full instruction text.
  .get('/image/prompt', promptDoc, zValidator('query', questionImagePromptQuerySchema), async (c) => {
    const { subjectId, imageCount, note } = c.req.valid('query');
    console.log(`GET /api/question/image/prompt subjectId=${subjectId} imageCount=${imageCount}`);
    const db = c.get('db');

    const { subject, concepts, tags } = await loadPromptInputs(db, subjectId);
    const userPrompt = buildQuestionExtractPrompt(subject.name, concepts, tags, imageCount, note);

    // Returned as the same two parts the API sends, not pre-joined: a GUI
    // with a system-instruction field (AI Studio) reproduces the
    // automatic path exactly when each half goes in its own box, and
    // joining them here would throw away the boundary that makes that
    // possible. A GUI with only one message box can still paste them one
    // after the other.
    return c.json({
      subjectId,
      subjectName: subject.name,
      imageCount,
      systemInstruction: QUESTION_EXTRACT_INSTRUCTION.trim(),
      userPrompt,
    } satisfies z.infer<typeof getQuestionImagePromptResponseSchema>);
  })
  // Draft-generation, not persistence: takes the screenshots of one upload
  // -- one question or several, in one image or a few crops -- and hands
  // back the array an admin then reviews (and edits) in the preview page
  // before POSTing it to / above. An array because the count is not known
  // in advance and because a GROUP plus its children is one element of it;
  // the result is meant to drop straight into POST /'s `questions` field.
  // Nothing is written here,
  // which is why it returns 200 with no ids rather than 201 -- the same
  // screenshot can be re-run as many times as it takes to get a usable
  // draft.
  .post('/image', imageDoc, zValidator('json', questionImageBodySchema), async (c) => {
    const { subjectId, images, note } = c.req.valid('json');
    console.log(`POST /api/question/image subjectId=${subjectId} images=${images.length}`);
    const db = c.get('db');

    const { subject, concepts, tags } = await loadPromptInputs(db, subjectId);

    const raw = await generateJsonFromImages(
      QUESTION_EXTRACT_INSTRUCTION,
      buildQuestionExtractPrompt(subject.name, concepts, tags, images.length, note),
      images,
      questionImageResponseJsonSchema
    );

    let payload: unknown;
    try {
      payload = JSON.parse(raw);
    } catch {
      // Truncated: the opening of a malformed reply is enough to
      // diagnose it, and the rest is unbounded model output.
      console.error('AI response was not valid JSON', raw.slice(0, 1000));
      throw new BadGatewayError('AI response was not valid JSON', 'AI_INVALID_JSON');
    }

    const parsed = questionImageAiSchema.safeParse(payload);
    if (!parsed.success) {
      console.error('AI response did not match the question schema', parsed.error.issues);
      throw new BadGatewayError(
        'AI response did not match the expected question format',
        'AI_INVALID_SHAPE'
      );
    }

    // Hallucinated concept ids are dropped rather than rejected -- the
    // admin re-picks concepts in the preview page anyway, so a bad id is
    // not worth failing an otherwise good transcription over. Nulls are
    // flattened to undefined here so the result can be handed straight to
    // POST / as its `questions` array.
    const validConceptIds = new Set(concepts.map((concept) => concept.id));
    // Tags go through the same allowlist, and then through one more step
    // the concepts don't need: an empty result is dropped rather than sent
    // as []. tagIds is optional all the way down (prompt, this response,
    // POST /'s body), so "the model picked no tag" and "there was no tag
    // to pick" are both just an absent field -- and the preview page reads
    // an absent field as "leave the admin's own tag picks alone".
    const validTagIds = new Set(tags.map((tag) => tag.id));
    const pickTagIds = (ids: number[] | null | undefined) => {
      const picked = (ids ?? []).filter((id) => validTagIds.has(id));
      return picked.length > 0 ? picked : undefined;
    };
    const questions = parsed.data.map((item) => ({
      type: item.type,
      content: item.content,
      options: item.options ?? undefined,
      answer: item.answer ?? undefined,
      difficulty: item.difficulty,
      conceptIds: (item.conceptIds ?? []).filter((id) => validConceptIds.has(id)),
      tagIds: pickTagIds(item.tagIds),
      // Children's ids go through the same allowlist as the parent's --
      // the model picks from one list, so a hallucination is as likely on
      // a sub-question as on the group, and an unfiltered bad id here
      // would fail the whole batch at POST / instead of being quietly
      // dropped like the parent's.
      childQuestions: item.childQuestions?.map((child) => ({
        ...child,
        conceptIds: (child.conceptIds ?? []).filter((id) => validConceptIds.has(id)),
      })),
    }));

    return c.json({
      subjectId,
      questions,
    } satisfies z.infer<typeof postQuestionImageResponseSchema>);
  })
  .put('/:id', updateDoc, zValidator('json', questionUpdateBodySchema), async (c) => {
    const db = c.get('db');
    const id = Number(c.req.param('id'));
    const data = c.req.valid('json');
    console.log(`PUT /api/question/${id} type=${data.type} examId=${data.examId}`);

    const [found] = await db.select().from(questionTable).where(eq(questionTable.id, id));
    if (found === undefined) throw new NotFoundError(`question ${id} not found`);
    // A child has no exam link and no tags, so this body does not describe
    // one: `examId` is required here, and writing it would give the child
    // an exam row that createOneQuestion never creates and that nothing
    // reads. Refused rather than accepted-and-ignored, the same way
    // PUT /:id/enabled refuses a child.
    if (found.parentId !== null)
      throw new BadRequestError(
        `question ${id} is a sub-question; update it through PUT /api/question/${found.parentId}/child/${id}`
      );

    assertNoImagePlaceholder(data.content, 'content');
    assertClozeBlanksMatchAnswer(data.type, data.content, data.answer, `question ${id}`);

    await validateExamForSubject(db, found.subjectId, data.examId);

    await db
      .update(questionTable)
      .set({
        type: data.type,
        isGroup: data.type === 'GROUP',
        content: data.content ?? null,
        options: data.options ?? null,
        answer: data.answer ?? null,
        difficulty: data.difficulty,
        updatedAt: new Date(),
      })
      .where(eq(questionTable.id, id));

    // Full-set replace, same as subject's /:id/category -- a question
    // only ever has one exam in practice despite the M:N schema.
    await db.delete(questionExamTable).where(eq(questionExamTable.questionId, id));
    await db.insert(questionExamTable).values({ questionId: id, examId: data.examId });

    // The one diffed trigger (see markFacebookPostStale): the admin page
    // sends this route on every save, so taking the call itself as proof
    // of a content change would publish a duplicate post each time
    // someone edited a tag. content is also the only field that reaches
    // the image -- htmlSnapshot renders nothing else, so a new answer or
    // difficulty does not need a new post.
    await markFacebookPostStale(db, found, {
      repost: (data.content ?? null) !== found.content,
    });

    const [updated] = await db.select().from(questionTable).where(eq(questionTable.id, id));
    return c.json(toQuestionRowDto(updated) satisfies z.infer<typeof questionRowSchema>);
  })
  .put(
    '/:id/child/:childId',
    updateChildDoc,
    zValidator('json', childQuestionSchema),
    async (c) => {
      const db = c.get('db');
      const id = Number(c.req.param('id'));
      const childId = Number(c.req.param('childId'));
      const data = c.req.valid('json');
      console.log(`PUT /api/question/${id}/child/${childId} type=${data.type}`);

      const [child] = await db
        .select()
        .from(questionTable)
        .where(eq(questionTable.id, childId));
      // One 404 for both halves on purpose: a child id that exists under
      // some *other* parent is not this group's to edit, and saying which
      // of the two was wrong would answer a question the caller has no
      // business asking.
      if (child === undefined || child.parentId !== id)
        throw new NotFoundError(`question ${id} has no sub-question ${childId}`);

      assertNoImagePlaceholder(data.content, 'content');
      // No assertClozeBlanksMatchAnswer: childQuestionSchema's type enum
      // has no CLOZE in it, so the check would return at its first line.

      const conceptIdsSet = [...new Set(data.conceptIds ?? [])];
      if (conceptIdsSet.length > 0)
        await validateConceptsForSubject(db, child.subjectId, conceptIdsSet);

      await db
        .update(questionTable)
        .set({
          type: data.type,
          sortOrder: data.sortOrder,
          content: data.content,
          options: data.options,
          answer: data.answer,
          difficulty: data.difficulty,
          updatedAt: new Date(),
        })
        // isGroup is left alone rather than written false: the enum above
        // cannot carry GROUP, so a child's stays what creation set.
        // adjustedDifficulty is left alone for the reason PUT /:id leaves
        // it alone -- it is the drifted figure, not the seed.
        .where(eq(questionTable.id, childId));

      // The child's own links are replaced outright, and count toward
      // nothing: numberOfQuestions measures questions a user can be
      // *given*, and a 題組 is one of those however many children name the
      // same concept. createOneQuestion skips them for that reason too.
      await db.delete(questionConceptTable).where(eq(questionConceptTable.questionId, childId));
      if (conceptIdsSet.length > 0)
        await db
          .insert(questionConceptTable)
          .values(conceptIdsSet.map((conceptId) => ({ questionId: childId, conceptId })));

      // The parent has to stay a superset of every child's concepts --
      // every concept filter in this file (the admin list, /count, the
      // adaptive pools) resolves question_concept against top-level rows,
      // so a concept living only on a child is invisible to all three and
      // a group whose concepts had all moved down would stop being served
      // at all. createOneQuestion establishes that by merging; this keeps
      // it.
      //
      // Additive only, and that asymmetry is deliberate: the parent's link
      // rows are the merged set, so nothing records which of them the
      // parent named itself. Dropping a concept from this child cannot
      // tell whether the parent still wants it, and guessing would quietly
      // narrow what the group is served for. Removing one from the parent
      // is PUT /:id/concept, which is what the admin form's own 觀念 field
      // already sends.
      const parentLinks = await db
        .select({ conceptId: questionConceptTable.conceptId })
        .from(questionConceptTable)
        .where(eq(questionConceptTable.questionId, id));
      const parentConceptIds = new Set(parentLinks.map((link) => link.conceptId));
      const missing = conceptIdsSet.filter((conceptId) => !parentConceptIds.has(conceptId));
      if (missing.length > 0) {
        await db
          .insert(questionConceptTable)
          .values(missing.map((conceptId) => ({ questionId: id, conceptId })));
        // +1 each, matching PUT /:id/concept: these are new concepts for
        // the *group*, which is the servable question being counted.
        for (const conceptId of missing)
          await db
            .update(conceptTable)
            .set({ numberOfQuestions: sql`${conceptTable.numberOfQuestions} + 1` })
            .where(eq(conceptTable.id, conceptId));
      }

      // Resolves to the parent by itself (`parentId ?? id`), which is
      // where fb_post_id and fb_caption_dirty live. A child's content is
      // part of the group's rendered image, so changing it is a repost.
      await markFacebookPostStale(db, child, { repost: data.content !== child.content });

      const [updated] = await db
        .select()
        .from(questionTable)
        .where(eq(questionTable.id, childId));
      return c.json(toQuestionRowDto(updated) satisfies z.infer<typeof questionRowSchema>);
    }
  )
  .delete('/:id', deleteDoc, async (c) => {
    const db = c.get('db');
    const id = Number(c.req.param('id'));
    console.log(`DELETE /api/question/${id}`);

    const [found] = await db.select().from(questionTable).where(eq(questionTable.id, id));
    if (found === undefined) throw new NotFoundError(`question ${id} not found`);

    // Symmetric with creation's +1 -- a deleted question should no longer
    // count toward its concepts' numberOfQuestions.
    const conceptLinks = await db
      .select({ conceptId: questionConceptTable.conceptId })
      .from(questionConceptTable)
      .where(eq(questionConceptTable.questionId, id));
    for (const link of conceptLinks)
      await db
        .update(conceptTable)
        .set({ numberOfQuestions: sql`${conceptTable.numberOfQuestions} - 1` })
        .where(eq(conceptTable.id, link.conceptId));

    await db.delete(questionTagTable).where(eq(questionTagTable.questionId, id));
    await db.delete(questionConceptTable).where(eq(questionConceptTable.questionId, id));
    await db.delete(questionExamTable).where(eq(questionExamTable.questionId, id));
    // A 題組's children carry concept links of their own, and
    // question_concept's FK to question(id) has no ON DELETE CASCADE, so
    // those rows have to go before the child rows they point at -- the
    // delete below fails outright otherwise. Children still hold no
    // exam/tag links, so there is no equivalent for those two.
    //
    // numberOfQuestions is deliberately left alone here: it was only ever
    // incremented for the parent's merged set, which the loop above has
    // already decremented.
    const childRows = await db
      .select({ id: questionTable.id })
      .from(questionTable)
      .where(eq(questionTable.parentId, id));
    if (childRows.length > 0)
      await db.delete(questionConceptTable).where(
        inArray(
          questionConceptTable.questionId,
          childRows.map((row) => row.id)
        )
      );
    await db.delete(questionTable).where(eq(questionTable.parentId, id));
    await db.delete(questionTable).where(eq(questionTable.id, id));

    return c.body(null, 204);
  })
  .get('/:id/tag', getTagDoc, async (c) => {
    const db = c.get('db');
    const id = Number(c.req.param('id'));
    console.log(`GET /api/question/${id}/tag`);

    const [found] = await db.select().from(questionTable).where(eq(questionTable.id, id));
    if (found === undefined) throw new NotFoundError(`question ${id} not found`);

    const links = await db
      .select({ tagId: questionTagTable.tagId })
      .from(questionTagTable)
      .where(eq(questionTagTable.questionId, id));

    return c.json({ tagIds: links.map((l) => l.tagId) });
  })
  // Its own endpoint rather than a field on PUT /:id, for the same reason
  // tag/concept have theirs: the admin list toggles this on a row without
  // having the rest of the question loaded to send back.
  .put('/:id/enabled', enabledDoc, zValidator('json', questionEnabledBodySchema), async (c) => {
    const db = c.get('db');
    const id = Number(c.req.param('id'));
    const { enabled } = c.req.valid('json');
    console.log(`PUT /api/question/${id}/enabled enabled=${enabled}`);

    const [found] = await db.select().from(questionTable).where(eq(questionTable.id, id));
    if (found === undefined) throw new NotFoundError(`question ${id} not found`);
    // A child is only ever reached through its parent, so toggling one on
    // its own would have no effect a user could see -- better to say so
    // than to accept the write and appear to have done something.
    if (found.parentId !== null)
      throw new BadRequestError('a child question follows its parent; enable the group instead');

    const now = new Date();
    await db
      .update(questionTable)
      .set({ enabled, updatedAt: now })
      .where(eq(questionTable.id, id));
    // Keeps a group's children from contradicting it (see createOneQuestion).
    await db
      .update(questionTable)
      .set({ enabled, updatedAt: now })
      .where(eq(questionTable.parentId, id));

    // The auto-post rule disarms itself when it runs out of postable
    // questions, and since questions are now created disabled, creation
    // alone no longer gives it anything to do -- enabling is the moment
    // that does. Best-effort, same as in POST /.
    if (enabled) await enableFacebookEventBridge();

    return c.json({
      id,
      enabled,
    } satisfies z.infer<typeof putQuestionEnabledResponseSchema>);
  })
  .put('/:id/tag', putTagDoc, zValidator('json', questionTagBodySchema), async (c) => {
    const db = c.get('db');
    const id = Number(c.req.param('id'));
    const { tagIds } = c.req.valid('json');
    console.log(`PUT /api/question/${id}/tag tagIds=${tagIds.join(',')}`);

    const [found] = await db.select().from(questionTable).where(eq(questionTable.id, id));
    if (found === undefined) throw new NotFoundError(`question ${id} not found`);

    const tags = await validateTagsForSubject(db, found.subjectId, tagIds);

    await db.delete(questionTagTable).where(eq(questionTagTable.questionId, id));
    if (tags.length > 0)
      await db
        .insert(questionTagTable)
        .values(tags.map((tag) => ({ questionId: id, tagId: tag.id })));

    await markFacebookPostStale(db, found);

    const links = await db
      .select({ tagId: questionTagTable.tagId })
      .from(questionTagTable)
      .where(eq(questionTagTable.questionId, id));
    return c.json({ tagIds: links.map((l) => l.tagId) });
  })
  .get('/:id/concept', getConceptDoc, async (c) => {
    const db = c.get('db');
    const id = Number(c.req.param('id'));
    console.log(`GET /api/question/${id}/concept`);

    const [found] = await db.select().from(questionTable).where(eq(questionTable.id, id));
    if (found === undefined) throw new NotFoundError(`question ${id} not found`);

    const links = await db
      .select({ conceptId: questionConceptTable.conceptId })
      .from(questionConceptTable)
      .where(eq(questionConceptTable.questionId, id));

    return c.json({
      conceptIds: links.map((l) => l.conceptId),
    } satisfies z.infer<typeof questionConceptResponseSchema>);
  })
  .put(
    '/:id/concept',
    putConceptDoc,
    zValidator('json', questionConceptBodySchema),
    async (c) => {
      const db = c.get('db');
      const id = Number(c.req.param('id'));
      const { conceptIds } = c.req.valid('json');
      console.log(`PUT /api/question/${id}/concept conceptIds=${conceptIds.join(',')}`);

      const [found] = await db.select().from(questionTable).where(eq(questionTable.id, id));
      if (found === undefined) throw new NotFoundError(`question ${id} not found`);

      const nextIdsSet = [...new Set(conceptIds)];
      await validateConceptsForSubject(db, found.subjectId, nextIdsSet);

      const currentLinks = await db
        .select({ conceptId: questionConceptTable.conceptId })
        .from(questionConceptTable)
        .where(eq(questionConceptTable.questionId, id));
      const currentIdsSet = new Set(currentLinks.map((l) => l.conceptId));
      const nextIds = new Set(nextIdsSet);

      // Keep each concept's numberOfQuestions accurate rather than just
      // replacing the link rows -- it feeds the adaptive question
      // selection algorithm's weighting, so a stale count after an edit
      // would quietly bias that.
      const added = nextIdsSet.filter((cid) => !currentIdsSet.has(cid));
      const removed = [...currentIdsSet].filter((cid) => !nextIds.has(cid));
      for (const conceptId of added)
        await db
          .update(conceptTable)
          .set({ numberOfQuestions: sql`${conceptTable.numberOfQuestions} + 1` })
          .where(eq(conceptTable.id, conceptId));
      for (const conceptId of removed)
        await db
          .update(conceptTable)
          .set({ numberOfQuestions: sql`${conceptTable.numberOfQuestions} - 1` })
          .where(eq(conceptTable.id, conceptId));

      await db.delete(questionConceptTable).where(eq(questionConceptTable.questionId, id));
      await db
        .insert(questionConceptTable)
        .values(nextIdsSet.map((conceptId) => ({ questionId: id, conceptId })));

      await markFacebookPostStale(db, found);

      const links = await db
        .select({ conceptId: questionConceptTable.conceptId })
        .from(questionConceptTable)
        .where(eq(questionConceptTable.questionId, id));
      return c.json({
        conceptIds: links.map((l) => l.conceptId),
      } satisfies z.infer<typeof questionConceptResponseSchema>);
    }
  );
