/**
 * The figures in a question's content: the placeholders still to fill, and
 * the ones already uploaded.
 *
 * Text in, tokens out. It works on the raw string rather than parsed HTML
 * or JSON because both callers need it to: `/admin/subject/new-question`
 * runs it over a draft that may not be valid JSON yet, and
 * `/admin/question`'s editor runs it over content being typed.
 */

/**
 * A placeholder the extraction prompt left behind, scheme and all.
 *
 * The scheme has to be part of the match: the prompt writes
 * `src="https://img-placeholder-1"`, so replacing only the
 * `img-placeholder-1` part would leave `https://` glued to the front of
 * the real URL and produce `https://https://bucket...`. Optional, because
 * a reply that omitted the scheme should still be fixable.
 */
const PLACEHOLDER_PATTERN = /(?:https?:\/\/)?img-placeholder-\d+/g;

/**
 * A figure this app has already uploaded.
 *
 * Narrow on purpose: only `questions/figures/`, the prefix
 * `POST /api/question/image/figure` writes to. An image pasted in from
 * somewhere else is left alone, because "replace" here means uploading a
 * new object and rewriting the URL, and we cannot rewrite a URL we do not
 * own -- the row would offer a button that could only produce a second,
 * unrelated image. The character class excludes the quote and angle
 * brackets that end an attribute, which is also what stops a greedy match
 * running from one figure's URL into the next one's.
 */
const FIGURE_URL_PATTERN =
  /https?:\/\/[^\s"'<>]*\/questions\/figures\/[^\s"'<>]+/g;

/** The token substring the API refuses to store. */
const PLACEHOLDER_TOKEN = "img-placeholder";

/** One figure in the text: a placeholder to fill, or an upload to replace. */
export type FigureSlot = {
  /** The exact substring to swap for a freshly uploaded URL. */
  token: string;
  filled: boolean;
};

/**
 * Whether content still holds a placeholder, which the API refuses.
 *
 * `assertNoImagePlaceholder` in `backend_new/src/routes/question.ts`
 * answers 400 for this, on the question route and on the sub-question one
 * alike, and it tests the bare token case-insensitively -- so this does
 * too, rather than reusing [PLACEHOLDER_PATTERN], which also requires the
 * `-N` suffix. A placeholder written without a number is still refused by
 * the API, so it has to be caught here.
 */
export const hasFigurePlaceholder = (content: string): boolean =>
  content.toLowerCase().includes(PLACEHOLDER_TOKEN);

/**
 * Every figure in the text, deduplicated, placeholders first.
 *
 * Placeholders lead because they are the blocker: content holding one
 * cannot be saved at all. Within each group the order is the order of
 * first appearance, which is the order the figures appear in the
 * question -- that is how an admin knows which crop goes where.
 */
export const figureSlots = (text: string): FigureSlot[] =>
  [...new Set(text.match(PLACEHOLDER_PATTERN) ?? [])]
    .map((token) => ({ token, filled: false }))
    .concat(
      [...new Set(text.match(FIGURE_URL_PATTERN) ?? [])].map((token) => ({
        token,
        filled: true,
      })),
    );

/**
 * The text with every occurrence of one token swapped for `url`.
 *
 * Split and rejoin rather than a regex, so no part of the token has to be
 * escaped -- a token here is either a placeholder or a whole URL, and a
 * URL is mostly regex metacharacters.
 *
 * The digit test is the reason this is not a plain `replaceAll`: without
 * it, swapping `img-placeholder-1` would also rewrite the front of
 * `img-placeholder-10` and corrupt it. A token followed by another digit
 * is a longer token that merely starts with this one, so the separator
 * goes back untouched.
 */
export const replaceFigureToken = (
  text: string,
  token: string,
  url: string,
): string =>
  text
    .split(token)
    .reduce(
      (out, part, i) =>
        i === 0
          ? part
          : /^[0-9]/.test(part)
            ? `${out}${token}${part}`
            : `${out}${url}${part}`,
      "",
    );
