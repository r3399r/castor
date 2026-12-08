/**
 * The values question.type takes, and the subset a 題組's sub-question
 * may be: GROUP is excluded because a 題組 does not nest, CLOZE because
 * its blanks live on the one row.
 *
 * Here rather than in routes/question.ts, where they started, because
 * routes/subject.ts needs them too -- GET /:id/practice intersects a
 * subject's own types with this list -- and a route importing another
 * route for a constant is a dependency neither file wants.
 *
 * Every write schema in routes/question.ts builds its enum from these,
 * and so does the JSON Schema handed to Gemini, so each list exists once
 * rather than once per schema. Read paths deliberately do not narrow to
 * it -- see questionTypeSchema in that file for why a *response* cannot
 * promise one of these.
 *
 * Declared as const so z.enum accepts them; a membership test against a
 * plain string uses .some(), which needs no cast.
 *
 * questionPrompt.sync.test.ts holds the extraction prompt's own type
 * lists against these. The webapp has its own copy of the same six, in
 * webapp/lib/questionType.ts with the 中文 labels: the API cannot be the
 * source for it, because responses type `type` as a plain string.
 */
export const QUESTION_TYPE_ENUM = [
  'GROUP',
  'SINGLE',
  'MULTIPLE',
  'TRUE_FALSE',
  'FILL',
  'CLOZE',
] as const;
export const CHILD_QUESTION_TYPE_ENUM = ['SINGLE', 'MULTIPLE', 'TRUE_FALSE', 'FILL'] as const;
