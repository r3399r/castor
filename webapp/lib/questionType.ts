/**
 * The values question.type takes, their 中文 labels, and the subset a
 * 題組's sub-question may be.
 *
 * A copy of what the backend validates writes against (the enums in
 * backend_new/src/routes/question.ts), not something derived from it: the
 * API types the field as a plain string on purpose -- the column is a
 * varchar holding rows that predate that validation, so a *response*
 * cannot promise one of these -- which means types/openapi.d.ts gives
 * `string` and the list cannot be read off the generated types. One copy
 * here at least keeps the admin pages, the practice page and the review
 * pages agreeing with each other; it has to be edited alongside the
 * backend's enums.
 *
 * Left as string[] rather than a const tuple so a value of unknown
 * provenance -- a question's type as the API handed it over -- can still
 * be checked against it without a cast.
 */
export const QUESTION_TYPES = ['GROUP', 'SINGLE', 'MULTIPLE', 'TRUE_FALSE', 'FILL', 'CLOZE']

// The parent's list minus the two a sub-question cannot be: GROUP, since
// a 題組 does not nest, and CLOZE. Both are absent from
// childQuestionSchema's enum in backend_new/src/routes/question.ts, which
// is what the save is validated against -- offering a type it rejects
// would be a 400 the admin only sees after filling the form in.
export const CHILD_QUESTION_TYPES = QUESTION_TYPES.filter((t) => t !== 'GROUP' && t !== 'CLOZE')

// Keyed by string rather than by the list above: a row whose type is none
// of them still has to render as something, so every call site falls back
// to the raw value.
export const typeLabel: Record<string, string> = {
  SINGLE: '單選題',
  MULTIPLE: '多選題',
  TRUE_FALSE: '是非題',
  FILL: '選填題',
  CLOZE: '填空題',
  GROUP: '題組',
}
