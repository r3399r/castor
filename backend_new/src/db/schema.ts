import {
  AnyMySqlColumn,
  boolean,
  char,
  date,
  datetime,
  double,
  int,
  mysqlTable,
  primaryKey,
  smallint,
  text,
  tinyint,
  varchar,
} from 'drizzle-orm/mysql-core';

export const categoryTable = mysqlTable('category', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  name: varchar('name', { length: 255 }).notNull(),
  // Which exam family the category belongs to, and the only thing that tells
  // them apart. The list of families lives in src/lib/categoryKind.ts and is
  // served by GET /api/category/kind, so adding a fourth touches no frontend.
  //
  // varchar, not an ENUM: this schema holds no ENUM anywhere, and widening
  // one means rewriting the table. The closed set is enforced by that lib
  // through the request schema, not by the column -- so the response
  // describes it as a string, the same way payment.ts does for
  // choosePayment.
  kind: varchar('kind', { length: 20 }).notNull().default('admission'),
  // mode: 'date' (not 'string') so the mysql2 driver formats the value for
  // MySQL's DATETIME literal syntax itself -- that format isn't ISO 8601
  // ('T'/'Z'), and passing an ISO string through as mode: 'string' fails
  // with ER_TRUNCATED_WRONG_VALUE. Still serializes back to an ISO string
  // in JSON responses via Date.prototype.toJSON, so the API shape is
  // unchanged.
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

export const subjectTable = mysqlTable('subject', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  name: varchar('name', { length: 255 }).notNull(),
  sortOrder: tinyint('sort_order', { unsigned: true }).notNull().default(0),
  // Median (p50) of reply.durationMs across every reply to a question in
  // this subject -- structural half of the points time-weight (reply.ts):
  // "is this subject inherently slower than the platform average". Same
  // NULL-until-enough-data semantics as question.durationMedianMs (see
  // questionStat.ts's MIN_SUBJECT_SAMPLES).
  durationMedianMs: int('duration_median_ms', { unsigned: true }),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

export const subjectCategoryTable = mysqlTable(
  'subject_category',
  {
    subjectId: int('subject_id', { unsigned: true })
      .notNull()
      .references(() => subjectTable.id),
    categoryId: int('category_id', { unsigned: true })
      .notNull()
      .references(() => categoryTable.id),
  },
  (table) => [primaryKey({ columns: [table.subjectId, table.categoryId] })]
);

export const examTable = mysqlTable('exam', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  name: varchar('name', { length: 255 }).notNull(),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

export const examSubjectTable = mysqlTable(
  'exam_subject',
  {
    examId: int('exam_id', { unsigned: true })
      .notNull()
      .references(() => examTable.id),
    subjectId: int('subject_id', { unsigned: true })
      .notNull()
      .references(() => subjectTable.id),
  },
  (table) => [primaryKey({ columns: [table.examId, table.subjectId] })]
);

// One-to-many with subject (subjectId is a plain required attribute, not a
// join table) -- unlike category/exam, there's no separate relation-edit
// flow, it's just edited alongside name on the tag itself.
export const tagTable = mysqlTable('tag', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  name: varchar('name', { length: 255 }).notNull(),
  subjectId: int('subject_id', { unsigned: true })
    .notNull()
    .references(() => subjectTable.id),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

// Same one-to-many-with-subject shape as tag.
export const conceptGroupTable = mysqlTable('concept_group', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  name: varchar('name', { length: 255 }).notNull(),
  subjectId: int('subject_id', { unsigned: true })
    .notNull()
    .references(() => subjectTable.id),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

// One-to-many with concept_group, same shape as tag/concept_group's
// relation to subject. numberOfQuestions is populated elsewhere (counted
// as questions get added) -- not an admin-editable attribute, so it's
// never part of the create/update body, just left to its DB default.
export const conceptTable = mysqlTable('concept', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  name: varchar('name', { length: 255 }).notNull(),
  conceptGroupId: int('concept_group_id', { unsigned: true })
    .notNull()
    .references(() => conceptGroupTable.id),
  numberOfQuestions: int('number_of_questions', { unsigned: true })
    .notNull()
    .default(0),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

// One-to-many with category (like tag/concept_group's relation to
// subject), plus a sortOrder to control display order among a category's
// dimensions -- same shape as subject's own sortOrder.
export const filterDimensionTable = mysqlTable('filter_dimension', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  categoryId: int('category_id', { unsigned: true })
    .notNull()
    .references(() => categoryTable.id),
  name: varchar('name', { length: 255 }).notNull(),
  sortOrder: tinyint('sort_order', { unsigned: true }).notNull().default(0),
});

// One-to-many with filter_dimension, plus an optional self-referential
// parent -- an option can nest under an option from a preceding dimension
// in the same category, which is what lets the practice-page filter UI
// cascade (picking a parent option narrows which child options show next).
export const filterOptionTable = mysqlTable('filter_option', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  dimensionId: int('dimension_id', { unsigned: true })
    .notNull()
    .references(() => filterDimensionTable.id),
  parentId: int('parent_id', { unsigned: true }).references(
    (): AnyMySqlColumn => filterOptionTable.id
  ),
  name: varchar('name', { length: 255 }).notNull(),
});

// Many-to-many join recording which filter options apply to which
// subjects -- same shape as subject_category/exam_subject, no attributes
// of its own.
export const filterSubjectOptionTable = mysqlTable(
  'filter_subject_option',
  {
    subjectId: int('subject_id', { unsigned: true })
      .notNull()
      .references(() => subjectTable.id),
    optionId: int('option_id', { unsigned: true })
      .notNull()
      .references(() => filterOptionTable.id),
  },
  (table) => [primaryKey({ columns: [table.subjectId, table.optionId] })]
);

// Rows represent both top-level questions and GROUP-question children via
// the nullable self-referential parentId -- a GROUP question has
// isGroup=true, parentId=null, and its children are separate rows with
// their own type/content/options/answer, parentId pointing back at the
// parent, and sortOrder for their display order within the group.
export const questionTable = mysqlTable('question', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  uuid: varchar('uuid', { length: 36 }).notNull(),
  subjectId: int('subject_id', { unsigned: true })
    .notNull()
    .references(() => subjectTable.id),
  parentId: int('parent_id', { unsigned: true }).references(
    (): AnyMySqlColumn => questionTable.id
  ),
  fbPostId: varchar('fb_post_id', { length: 255 }),
  // Pending caption rewrite -- see db/table/question.sql. Written by the
  // question edit routes, cleared by facebookPoster once the new text is
  // on the existing post.
  fbCaptionDirty: boolean('fb_caption_dirty').notNull().default(false),
  isGroup: boolean('is_group').notNull().default(false),
  // Admin review gate -- see db/table/question.sql. Created false; only
  // question/adaptive, question/count and the Facebook auto-poster filter
  // on it, and only on top-level rows. Reply history and wrong-question
  // review deliberately do not: a question disabled after the fact must
  // not erase what a user already answered.
  enabled: boolean('enabled').notNull().default(false),
  type: varchar('type', { length: 255 }).notNull(),
  sortOrder: int('sort_order'),
  content: text('content'),
  options: varchar('options', { length: 255 }),
  answer: varchar('answer', { length: 255 }),
  difficulty: tinyint('difficulty', { unsigned: true }).notNull(),
  // Column name matches the "attemp_count" typo already baked into both
  // the deployed DB schema and the shared API type -- not fixing it here,
  // that would be a three-way (DB/backend/frontend) rename for no
  // behavioral gain.
  attempCount: int('attemp_count', { unsigned: true }).notNull().default(0),
  scoringTotal: double('scoring_total').notNull().default(0),
  adjustedDifficulty: double('adjusted_difficulty').notNull(),
  // 5th percentile of reply.durationMs for this question -- unlike
  // attempCount/scoringTotal, this isn't incrementally maintained per
  // reply (a percentile can't be updated that way), so it stays NULL
  // until some future batch job computes it.
  durationP5Ms: int('duration_p5_ms', { unsigned: true }),
  // Median (p50) of reply.durationMs for this question -- feeds the
  // points time-weight (reply.ts), not the anti-farming check (that's
  // durationP5Ms). NULL both before the nightly job first runs and
  // whenever this question has fewer than MIN_QUESTION_SAMPLES durations
  // (see questionStat.ts) -- a median from a handful of replies is too
  // noisy to trust, so the job explicitly resets it to NULL rather than
  // publishing an unstable value.
  durationMedianMs: int('duration_median_ms', { unsigned: true }),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// Many-to-many join between question and tag -- only ever populated on
// the parent of a GROUP question (children don't get their own tags).
export const questionTagTable = mysqlTable(
  'question_tag',
  {
    questionId: int('question_id', { unsigned: true })
      .notNull()
      .references(() => questionTable.id),
    tagId: int('tag_id', { unsigned: true })
      .notNull()
      .references(() => tagTable.id),
  },
  (table) => [primaryKey({ columns: [table.questionId, table.tagId] })]
);

// Many-to-many join between question and concept -- same shape as
// question_tag, but unlike it a GROUP question's children get rows here
// too: each sub-question links the concepts it tests, and the parent
// links the union of its own and all of theirs. The parent's row is what
// every concept filter matches (they all require `parent_id IS NULL`),
// and the children's are for display. See createOneQuestion.
export const questionConceptTable = mysqlTable(
  'question_concept',
  {
    questionId: int('question_id', { unsigned: true })
      .notNull()
      .references(() => questionTable.id),
    conceptId: int('concept_id', { unsigned: true })
      .notNull()
      .references(() => conceptTable.id),
  },
  (table) => [primaryKey({ columns: [table.questionId, table.conceptId] })]
);

// Many-to-many join between question and exam -- same shape as
// question_tag/question_concept.
export const questionExamTable = mysqlTable(
  'question_exam',
  {
    questionId: int('question_id', { unsigned: true })
      .notNull()
      .references(() => questionTable.id),
    examId: int('exam_id', { unsigned: true })
      .notNull()
      .references(() => examTable.id),
  },
  (table) => [primaryKey({ columns: [table.questionId, table.examId] })]
);

// Rows here come from the app's own sign-in flow (Firebase), never from
// this admin panel -- there's no create/update/delete route for it.
export const userTable = mysqlTable('user', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  firebaseUid: varchar('firebase_uid', { length: 128 }).notNull(),
  email: varchar('email', { length: 255 }),
  name: varchar('name', { length: 255 }),
  avatar: text('avatar'),
  // Spendable balance -- decreases when spent. Distinct from
  // lifetimePoints (below) so spending never hurts leaderboard rank.
  totalPoints: int('total_points', { unsigned: true }).notNull().default(0),
  // Only ever increases; leaderboard ranks on this, not totalPoints.
  lifetimePoints: int('lifetime_points', { unsigned: true }).notNull().default(0),
  lastLoginAt: datetime('last_login_at', { mode: 'date', fsp: 3 }),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// A question served to a user by adaptive selection that they haven't
// answered yet -- exists so a second adaptive fetch before the reply
// lands doesn't hand out a different question for work already in
// flight. Cleared once the user replies (elsewhere, not in this file).
export const pendingReplyTable = mysqlTable('pending_reply', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  questionId: int('question_id', { unsigned: true })
    .notNull()
    .references(() => questionTable.id),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// One row per submitted answer. parentId mirrors question.parentId (set
// when the reply is for a GROUP question's child), so replies belonging
// to the same group can be found without joining back through question.
export const replyTable = mysqlTable('reply', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  questionId: int('question_id', { unsigned: true })
    .notNull()
    .references(() => questionTable.id),
  subjectId: int('subject_id', { unsigned: true })
    .notNull()
    .references(() => subjectTable.id),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  parentId: int('parent_id', { unsigned: true }).references(() => questionTable.id),
  score: double('score').notNull().default(0),
  awardedPoints: int('awarded_points', { unsigned: true }).notNull().default(0),
  repliedAnswer: varchar('replied_answer', { length: 255 }),
  durationMs: int('duration_ms', { unsigned: true }),
  // Set at write time from reply.ts's anti-farming check (durationMs vs
  // the question's durationP5Ms *as it stood then*, which drifts over
  // time and can't be reliably reconstructed later). questionStat.ts
  // excludes tooFast=true rows from duration_p5_ms/duration_median_ms
  // computation -- otherwise a flood of sub-threshold-fast replies would
  // still drag those stats down even though each one scored 0 points,
  // gradually lowering the very threshold used to detect them.
  tooFast: boolean('too_fast').notNull().default(false),
  repliedAt: datetime('replied_at', { mode: 'date', fsp: 3 }).notNull(),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// Per-user, per-concept mastery score that adaptive selection reads to
// pick questions near the user's current skill level. The scoring
// columns (attemptCount/scoringTotal/weightedSum/decaySum) are
// maintained by whatever grades replies elsewhere -- adaptive selection
// only ever reads mastery off this table, never writes it.
//
// `mastery` is a pure function of those four columns (src/lib/mastery.ts
// -- measured skill shrunk toward a prior by n / (n + K)), which is what
// makes a formula change recomputable in place rather than needing the
// replies replayed -- src/lib/mastery.ts carries the UPDATE that does
// it, under "Recomputing stored rows".
export const userConceptStatTable = mysqlTable('user_concept_stat', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  conceptId: int('concept_id', { unsigned: true })
    .notNull()
    .references(() => conceptTable.id),
  mastery: double('mastery'),
  attemptCount: int('attempt_count', { unsigned: true }).notNull().default(0),
  scoringTotal: double('scoring_total').notNull().default(0),
  lastAttemptAt: datetime('last_attempt_at', { mode: 'date', fsp: 3 }),
  weightedSum: double('weighted_sum').notNull().default(0),
  decaySum: double('decay_sum').notNull().default(0),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// A user-curated "wrong question" list. Rows are added elsewhere (not in
// this file) when the user gets a question wrong, but are never removed
// automatically just because a later attempt at the same question scores
// correctly -- only an explicit user action deletes a row (or leaves it,
// optionally with a note attached). At most one row per (userId,
// questionId) -- enforced by a UNIQUE KEY in db/table/user_wrong_question.sql,
// unlike user_concept_stat/pending_reply below, whose analogous
// one-row-per-user invariant is only app-enforced. score/wrongCount/
// lastWrongAt are updated on every subsequent wrong attempt at the same
// question (never on a correct one), so they always reflect the most
// recent wrong answer and how many times it's happened -- note and
// createdAt are the only fields a later wrong attempt leaves untouched.
export const userWrongQuestionTable = mysqlTable('user_wrong_question', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  questionId: int('question_id', { unsigned: true })
    .notNull()
    .references(() => questionTable.id),
  // Mirrors reply.parentId -- set when questionId is a GROUP question's
  // child, so wrong entries belonging to the same group can be found and
  // displayed together without joining back through question.
  parentId: int('parent_id', { unsigned: true }).references(() => questionTable.id),
  subjectId: int('subject_id', { unsigned: true })
    .notNull()
    .references(() => subjectTable.id),
  score: double('score').notNull().default(0),
  // The answer given on the attempt `score` and `lastWrongAt` describe --
  // same grain as those, and nullable because a row written before the
  // column existed has none. See the DDL for why this is stored rather
  // than joined back out of `reply`.
  repliedAnswer: varchar('replied_answer', { length: 255 }),
  wrongCount: int('wrong_count', { unsigned: true }).notNull().default(1),
  lastWrongAt: datetime('last_wrong_at', { mode: 'date', fsp: 3 }).notNull(),
  note: text('note'),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// One row per (user, subject, day) -- daily rollup that POST /reply
// upserts after every batch, and that the not-yet-ported user-history
// endpoint (GET /user/history in the legacy backend) will read from.
export const userStatHistoryTable = mysqlTable('user_stat_history', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  subjectId: int('subject_id', { unsigned: true })
    .notNull()
    .references(() => subjectTable.id),
  date: date('date', { mode: 'string' }).notNull(),
  weightedMastery: double('weighted_mastery'),
  dailyAttempts: int('daily_attempts', { unsigned: true }).notNull().default(0),
  dailyCorrect: double('daily_correct').notNull().default(0),
  // Earn-only, unaffected by spending -- same reasoning as
  // userTable.lifetimePoints.
  dailyPoints: int('daily_points', { unsigned: true }).notNull().default(0),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// Ledger of every point movement -- earned from a reply (type =
// EARN_REPLY, replyId set) or spent (type = SPEND_*, replyId null).
// amount is signed (positive = earned, negative = spent) so SUM(amount)
// can be reconciled against userTable.totalPoints as a sanity check.
// balanceAfter is a denormalized snapshot so "what was my balance at
// this point" doesn't require replaying the whole ledger.
export const pointTransactionTable = mysqlTable('point_transaction', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  type: varchar('type', { length: 255 }).notNull(),
  amount: int('amount').notNull(),
  replyId: int('reply_id', { unsigned: true }).references(() => replyTable.id),
  balanceAfter: int('balance_after', { unsigned: true }).notNull(),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

// Store catalog for the box/guardian feature -- one row per redeemable
// guardian (name/cost mirror what used to be webapp's hardcoded
// storeEggs mock). No admin CRUD yet; managed by hand via
// db/script/v2.0.0/insert_guardian.sql and direct SQL updates, same as
// category's seed data.
//
// There is no `theme` column. It held a per-egg display label that was a
// copy of charity_category.name for the seven bound eggs and the
// sentence "any category" for the eighth, so every screen that showed it
// was showing either a duplicate or a constant. Dropped 2026-11-21; the
// screens read `category` off the response, and the null case is a label
// in the frontend because that is what it always was.
export const guardianTable = mysqlTable('guardian', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  code: varchar('code', { length: 50 }).notNull(),
  name: varchar('name', { length: 100 }).notNull(),
  cost: int('cost', { unsigned: true }).notNull(),
  // The public-interest category this species supports, or null for a
  // species not tied to one -- which is how the VIP guardian says its owner
  // may direct the donation at any category. Replaced an
  // unrestrictedCategory boolean that said the same thing without the
  // database being able to enforce it.
  categoryId: int('category_id', { unsigned: true }).references(() => charityCategoryTable.id),
  // Subscriber-only. store.ts's redeem answers SUBSCRIPTION_REQUIRED
  // without paid access; the shelf only locks the card. Replaced a
  // hardcoded `code = 'vip'` on 2026-11-21, so the paywall survives the
  // code being renamed -- which it was, to the species each egg depicts.
  // Independent of categoryId: the fennec egg sets both, either stands
  // alone.
  requiresSubscription: boolean('requires_subscription').notNull().default(false),
  sortOrder: tinyint('sort_order', { unsigned: true }).notNull().default(0),
  isActive: boolean('is_active').notNull().default(true),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// A user's redeemed guardian -- one row per (userId, guardianId), created
// by POST /store/redeem. Grows via guardian.ts's invest endpoint against
// a flat, global level-up curve; starts at level 1, xp 0.
export const userGuardianTable = mysqlTable('user_guardian', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  guardianId: int('guardian_id', { unsigned: true })
    .notNull()
    .references(() => guardianTable.id),
  level: int('level', { unsigned: true }).notNull().default(1),
  xp: int('xp', { unsigned: true }).notNull().default(0),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// Single-row table: the platform-wide median (p50) of reply.durationMs,
// the anchor the points time-weight compares each subject against (see
// reply.ts). No natural entity to hang this on (unlike question/subject),
// so it gets its own table rather than a column somewhere -- always
// exactly one row, upserted by the nightly questionStat.ts job.
export const durationGlobalStatTable = mysqlTable('duration_global_stat', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  medianMs: int('median_ms', { unsigned: true }).notNull(),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// One row per subscription *period*, not per user -- renewals and
// re-subscribes append, so the table carries both the current state and
// the history. See db/table/user_subscription.sql for why activeUserId
// exists: it is a generated column that is the user id while status is
// 'active' and NULL otherwise, which lets a plain UNIQUE index enforce
// "at most one active subscription per user" despite MySQL having no
// partial indexes. It is database-generated, so it is never written here.
export const userSubscriptionTable = mysqlTable('user_subscription', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  plan: varchar('plan', { length: 32 }).notNull(),
  status: varchar('status', { length: 16 }).notNull(),
  currentPeriodStart: datetime('current_period_start', { mode: 'date', fsp: 3 }).notNull(),
  currentPeriodEnd: datetime('current_period_end', { mode: 'date', fsp: 3 }).notNull(),
  provider: varchar('provider', { length: 32 }),
  providerRef: varchar('provider_ref', { length: 255 }),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// One row per recurring-payment agreement with the provider. Separate
// from userSubscriptionTable on purpose: that one is entitlement and
// must stay readable with the provider unreachable, this one is ECPay's
// state. activeUserId is database-generated (the user id while status is
// 'active', NULL otherwise) so a plain UNIQUE index can enforce "at most
// one live agreement per user" -- see db/table/payment_order.sql for why
// that failure is worth a generated column.
export const paymentOrderTable = mysqlTable('payment_order', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  plan: varchar('plan', { length: 32 }).notNull(),
  provider: varchar('provider', { length: 32 }).notNull().default('ecpay'),
  merchantTradeNo: varchar('merchant_trade_no', { length: 20 }).notNull(),
  status: varchar('status', { length: 16 }).notNull(),
  periodType: char('period_type', { length: 1 }).notNull(),
  frequency: smallint('frequency', { unsigned: true }).notNull(),
  execTimes: smallint('exec_times', { unsigned: true }).notNull(),
  periodAmount: int('period_amount', { unsigned: true }).notNull(),
  ecpayTradeNo: varchar('ecpay_trade_no', { length: 32 }),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
  cancelledAt: datetime('cancelled_at', { mode: 'date', fsp: 3 }),
});

// One row per authorisation notification, successes and failures alike.
// gwsr is ECPay's per-authorisation number and carries a UNIQUE index:
// it is what stops a retried webhook from granting a second period. It
// is nullable because a declined authorisation has no usable number, and
// UNIQUE ignores NULLs.
export const paymentChargeTable = mysqlTable('payment_charge', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  paymentOrderId: int('payment_order_id', { unsigned: true })
    .notNull()
    .references(() => paymentOrderTable.id),
  gwsr: varchar('gwsr', { length: 32 }),
  rtnCode: int('rtn_code').notNull(),
  rtnMsg: varchar('rtn_msg', { length: 255 }),
  amount: int('amount', { unsigned: true }).notNull(),
  authCode: varchar('auth_code', { length: 10 }),
  processDate: datetime('process_date', { mode: 'date', fsp: 3 }),
  totalSuccessTimes: int('total_success_times', { unsigned: true }),
  simulatePaid: boolean('simulate_paid').notNull().default(false),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

// One one-time purchase of a fixed number of access days. Its own table
// rather than a flavour of paymentOrder: that one is a recurring
// agreement, with a schedule, a cancel action and UNIQUE(activeUserId) so
// nobody holds two. A day pass has none of those, and buying a second one
// is fine. It also spends most of its life unpaid -- an ATM or
// convenience-store code is issued first and the money arrives whenever
// the consumer gets round to it.
//
// Entitlement stays in userSubscription, which a paid pass *extends*
// rather than adds a row to (that table allows one active row per user).
export const paymentPurchaseTable = mysqlTable('payment_purchase', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  plan: varchar('plan', { length: 32 }).notNull(),
  provider: varchar('provider', { length: 32 }).notNull().default('ecpay'),
  merchantTradeNo: varchar('merchant_trade_no', { length: 20 }).notNull(),
  // Both frozen at checkout, like donation.amount: the price and the
  // length are what was sold at that moment, and editing the catalog must
  // not rewrite what a past purchase says was bought.
  amount: int('amount', { unsigned: true }).notNull(),
  days: smallint('days', { unsigned: true }).notNull(),
  // Credit, ATM, CVS or BARCODE -- fixed per purchase, never ALL, because
  // the expiry parameter differs per method and StoreExpireDate means
  // minutes for CVS and days for BARCODE.
  choosePayment: varchar('choose_payment', { length: 16 }).notNull(),
  // created | awaiting | paid | expired | failed
  status: varchar('status', { length: 16 }).notNull(),
  // ECPay's own value, e.g. Credit_CreditCard or ATM_TAISHIN -- what we
  // sent as `Credit` comes back expanded. Also what decides whether a
  // refund is even possible: their DoAction covers credit card only.
  paymentType: varchar('payment_type', { length: 32 }),
  bankCode: varchar('bank_code', { length: 10 }),
  vAccount: varchar('v_account', { length: 32 }),
  paymentNo: varchar('payment_no', { length: 32 }),
  barcode1: varchar('barcode_1', { length: 32 }),
  barcode2: varchar('barcode_2', { length: 32 }),
  barcode3: varchar('barcode_3', { length: 32 }),
  // A moment, not the duration ECPay was sent: those units are not
  // comparable between methods and nothing downstream should have to
  // remember which was which.
  expireAt: datetime('expire_at', { mode: 'date', fsp: 3 }),
  ecpayTradeNo: varchar('ecpay_trade_no', { length: 32 }),
  paidAt: datetime('paid_at', { mode: 'date', fsp: 3 }),
  grantedUntil: datetime('granted_until', { mode: 'date', fsp: 3 }),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// A foundation or association the platform contributes to on a user's
// behalf once they grow a guardian to max level. Curated by hand through
// the admin UI; never deleted, because a past donation still has to
// render its recipient's name on the public record. isActive = false
// removes it from the chooser and nothing else.
// A public-interest category a donation can be directed at. Separate
// from guardian, which it used to be folded into via a guardian.theme
// column: a category can now be added without shipping a new egg,
// several eggs can share one category, and a species with no category at
// all (VIP) is expressible as categoryId null. That column survived the
// split as a display label holding a copy of `name` below, and was
// dropped on 2026-11-21.
//
// Watch the two column names from here on: userGuardian.guardianId is a
// *species*, donation.categoryId is a *category*. Both were guardianId
// before, in two tables, meaning two different things.
export const charityCategoryTable = mysqlTable('charity_category', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  // Stable slug, not shown to users -- the same role guardian.code plays
  // for artwork.
  code: varchar('code', { length: 50 }).notNull(),
  // The displayed name, e.g. '兒少、家庭與婦幼'. The one every screen
  // shows, now that guardian.theme no longer keeps a copy of it, and
  // unique so two categories cannot share a label.
  name: varchar('name', { length: 100 }).notNull(),
  sortOrder: smallint('sort_order', { unsigned: true }).notNull().default(0),
  // Inactive categories stay here: existing donations point at them and
  // the public record has to keep naming them. They drop out of the
  // picker only.
  isActive: boolean('is_active').notNull().default(true),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

export const charityOrganizationTable = mysqlTable('charity_organization', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  name: varchar('name', { length: 100 }).notNull(),
  // The Taiwanese unified business number -- the identifier that goes on
  // the transfer. Nullable (small associations are not always findable)
  // but unique when present, so one foundation cannot be entered twice
  // under two spellings.
  taxId: varchar('tax_id', { length: 8 }),
  introduction: text('introduction').notNull(),
  websiteUrl: varchar('website_url', { length: 500 }),
  logoUrl: varchar('logo_url', { length: 500 }),
  sortOrder: smallint('sort_order', { unsigned: true }).notNull().default(0),
  isActive: boolean('is_active').notNull().default(true),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// Which public-interest categories an organisation is offered under.
// Many-to-many because a large foundation plausibly belongs under two at
// once (child welfare and education, say).
export const charityOrganizationCategoryTable = mysqlTable(
  'charity_organization_category',
  {
    organizationId: int('organization_id', { unsigned: true })
      .notNull()
      .references(() => charityOrganizationTable.id),
    categoryId: int('category_id', { unsigned: true })
      .notNull()
      .references(() => charityCategoryTable.id),
  },
  (table) => [primaryKey({ columns: [table.organizationId, table.categoryId] })]
);

// One actual transfer of money to one organisation. Payouts are batched
// because a NT$100 wire costs more in fees than it carries; a
// one-at-a-time payout is just a batch holding one donation.
export const donationBatchTable = mysqlTable('donation_batch', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  organizationId: int('organization_id', { unsigned: true })
    .notNull()
    .references(() => charityOrganizationTable.id),
  // What actually left the bank account. The member count and their
  // subtotal are deliberately NOT stored -- they are aggregated from
  // donation.batchId on read, since a batch's membership is frozen once
  // created. transferredAmount minus that subtotal is the platform's
  // top-up, which is how the public page labels it; a negative
  // difference means less was sent than promised and must not publish.
  transferredAmount: int('transferred_amount', { unsigned: true }).notNull(),
  // The date the money moved, not the date this row was typed in.
  transferredAt: datetime('transferred_at', { mode: 'date', fsp: 3 }).notNull(),
  reference: varchar('reference', { length: 100 }),
  note: text('note'),
  published: boolean('published').notNull().default(false),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// Proof a batch was paid: transfer slip, the receipt the organisation
// issued, a thank-you letter. Its own table because one payout routinely
// produces several documents, arriving at different times.
export const donationBatchEvidenceTable = mysqlTable('donation_batch_evidence', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  batchId: int('batch_id', { unsigned: true })
    .notNull()
    .references(() => donationBatchTable.id),
  // TRANSFER_RECEIPT, ORG_RECEIPT, THANK_YOU_LETTER -- a varchar rather
  // than an enum, matching pointTransaction.type: a new kind of proof
  // should not need a schema change.
  kind: varchar('kind', { length: 50 }).notNull(),
  url: varchar('url', { length: 500 }).notNull(),
  // Kept alongside the URL rather than parsed back out of it:
  // deleteFromS3 takes a key, and deriving one from a URL breaks
  // silently the moment the bucket or region changes.
  s3Key: varchar('s3_key', { length: 500 }).notNull(),
  caption: varchar('caption', { length: 255 }),
  sortOrder: smallint('sort_order', { unsigned: true }).notNull().default(0),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
});

// One user's contribution, earned by growing one guardian to max level and
// directed at one organisation. The user pays nothing; the platform
// does. The row is created when the user confirms a choice, not when the
// guardian maxes -- so a maxed guardian whose owner has not chosen yet has
// no row here, and the public page counts what is promised from
// userGuardian at max level instead of from SUM(amount) over this table.
export const donationTable = mysqlTable('donation', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  // The entitlement: one maxed guardian buys one choice. Its UNIQUE index
  // is the load-bearing constraint of the whole feature -- without it a
  // replayed confirmation becomes a second promise of real money.
  userGuardianId: int('user_guardian_id', { unsigned: true })
    .notNull()
    .references(() => userGuardianTable.id),
  // The category the user actually chose. Usually the category of the
  // guardian's own species, which is why it looks redundant -- but a
  // species with no category of its own (VIP, whose categoryId is null)
  // may pick any of them, so it cannot be recovered by joining through
  // userGuardian.
  categoryId: int('category_id', { unsigned: true })
    .notNull()
    .references(() => charityCategoryTable.id),
  organizationId: int('organization_id', { unsigned: true })
    .notNull()
    .references(() => charityOrganizationTable.id),
  // Frozen at confirmation, never read from a constant at display time:
  // the amount is still provisional and a later change must not rewrite
  // what past records say was promised.
  amount: int('amount', { unsigned: true }).notNull(),
  // NULL means awaiting payout, set means paid. No separate status
  // column (that would be two sources for one fact) and no disbursedAt
  // either, since that date belongs to donationBatch.transferredAt.
  batchId: int('batch_id', { unsigned: true }).references(() => donationBatchTable.id),
  confirmedAt: datetime('confirmed_at', { mode: 'date', fsp: 3 }).notNull(),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});

// A user's report that a question is wrong. questionId is the
// sub-question for a 題組, not the parent, because that is where the
// answer key and the explanation being disputed live; parentId and
// subjectId are derived from the question row by the route, never sent
// by the client. openUserQuestion is a generated column -- `user_id-
// question_id` while status is 'open', NULL otherwise -- so a plain
// UNIQUE index enforces "at most one open report per user per question"
// against a double-tapped submit, the same trick as
// userSubscription.activeUserId. Being database-generated, it is never
// written here. See db/table/question_report.sql for the kinds and the
// statuses.
export const questionReportTable = mysqlTable('question_report', {
  id: int('id', { unsigned: true }).autoincrement().primaryKey(),
  userId: int('user_id', { unsigned: true })
    .notNull()
    .references(() => userTable.id),
  questionId: int('question_id', { unsigned: true })
    .notNull()
    .references(() => questionTable.id),
  parentId: int('parent_id', { unsigned: true }).references(() => questionTable.id),
  subjectId: int('subject_id', { unsigned: true })
    .notNull()
    .references(() => subjectTable.id),
  kind: varchar('kind', { length: 32 }).notNull(),
  detail: text('detail'),
  status: varchar('status', { length: 16 }).notNull().default('open'),
  handledAt: datetime('handled_at', { mode: 'date', fsp: 3 }),
  createdAt: datetime('created_at', { mode: 'date', fsp: 3 }),
  updatedAt: datetime('updated_at', { mode: 'date', fsp: 3 }),
});
