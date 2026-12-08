import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { QUESTION_EXTRACT_INSTRUCTION } from 'src/lib/questionPrompt';
import { CHILD_QUESTION_TYPE_ENUM, QUESTION_TYPE_ENUM } from 'src/lib/questionType';

/**
 * QUESTION.md and `QUESTION_EXTRACT_INSTRUCTION` are the same document
 * twice: the admins read and iterate on the Markdown file, and the
 * constant is what the API lambda actually sends, because the bundle ships
 * without repo files beside it.
 *
 * The two were kept in step by a comment saying "edit both together",
 * which is not a mechanism. 2026-11-22 proved it: per-sub-question
 * `conceptIds` was documented in QUESTION.md and never added to the
 * constant, so the file the admins were reading described a field the
 * model had never been told about -- and nothing failed, because a prompt
 * cannot be wrong, only unhelpful. The extraction simply never produced
 * the field, which looks exactly like the model declining to use it.
 *
 * This is the mechanism. It compares the whole text, not a handful of
 * marker strings: a spot check only catches drift someone predicted.
 */
const REPO_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..', '..');

/**
 * Decodes the template literal's escapes, which are the one difference
 * between the two that is not drift.
 *
 * A literal backslash is written `\\` in the source and a literal backtick
 * `` \` ``, so the constant's runtime value already has them decoded --
 * except that the .md is read raw. Scanning for a backslash and taking the
 * next character verbatim handles both, and in the right order: two
 * separate `.replace` calls would turn a backslash followed by a backtick
 * into the wrong thing.
 */
const decodeEscapes = (text: string): string => {
  let out = '';
  for (let i = 0; i < text.length; i++) {
    if (text[i] === '\\' && i + 1 < text.length) {
      out += text[i + 1];
      i++;
    } else {
      out += text[i];
    }
  }
  return out;
};

describe('QUESTION_EXTRACT_INSTRUCTION', () => {
  it('is QUESTION.md verbatim', () => {
    const markdown = readFileSync(join(REPO_ROOT, 'QUESTION.md'), 'utf8').replace(/\r\n/g, '\n');

    // The constant's value is the already-decoded template literal, so
    // only the .md side needs decoding -- a `\\frac` in the source reaches
    // the model as `\frac`, and QUESTION.md writes `\frac`. Both sides go
    // through it so the comparison stays symmetric if one ever gains an
    // escape the other lacks.
    expect(decodeEscapes(QUESTION_EXTRACT_INSTRUCTION.trim())).toBe(
      decodeEscapes(markdown.trim())
    );
  });

  // Not a substitute for the comparison above -- it is there so a failure
  // of this file points at the right thing when someone has only edited
  // one side and cannot tell which.
  it('documents the fields POST /question actually accepts on a sub-question', () => {
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('題組的 conceptIds');
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('子題的 conceptIds 是選填');
  });

  // An upload holding several questions, and several crops holding one, are
  // the two readings the instruction has to keep apart -- it spent a long
  // time asserting the first was unusual ("通常回傳長度為 1 的 array"), which
  // is the kind of sentence that produces a draft missing half the paper
  // with nothing failing anywhere.
  it('tells the model an upload may hold several questions', () => {
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('可能是一道題目，也可能是多道題目');
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('不要只辨識第一道就停');
    // The merge rule it has to coexist with: crops of one question are
    // still one question.
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('要合併為一題');
  });

  // The prompt cannot be generated from the backend's enums: it documents
  // each type in prose -- what options and answer look like for one -- and
  // QUESTION.md, which this constant has to match verbatim, would carry
  // the list either way. What it can do is fail when the two drift. A
  // seventh type added to QUESTION_TYPE_ENUM breaks this test, which is
  // the only signal that the model was never told about it and that
  // QUESTION.md is missing the paragraphs describing it.
  it('offers the model exactly the types POST /question accepts', () => {
    const union = (types: readonly string[], separator: string) =>
      `"type": ${types.map((type) => `"${type}"`).join(separator)},`;

    // 題目格式（非題組）lists every type but GROUP, which gets its own block
    // below it -- and writes the union spaced out, unlike the children's.
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain(
      union(
        QUESTION_TYPE_ENUM.filter((type) => type !== 'GROUP'),
        ' | '
      )
    );
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('"type": "GROUP",');
    // 題組格式's childQuestions, the narrower list.
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain(union(CHILD_QUESTION_TYPE_ENUM, '|'));
  });

  // tagIds is picked from a second list the same way conceptIds is picked
  // from the first, and the only thing that stops it behaving like a
  // required field is the text saying so -- an edit that drops the
  // optionality has no other failure mode than tags being guessed.
  it('documents tagIds as optional and distinct from the concept list', () => {
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('## 標籤 tagIds');
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('conceptIds 必填，tagIds 選填');
    expect(QUESTION_EXTRACT_INSTRUCTION).toContain('沒有提供標籤清單時，不要輸出 tagIds');
  });
});
