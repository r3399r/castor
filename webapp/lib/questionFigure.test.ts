import { describe, expect, it } from "vitest";
import {
  figureSlots,
  hasFigurePlaceholder,
  replaceFigureToken,
} from "@/lib/questionFigure";

const FIGURE =
  "https://castor-public-bucket.s3.ap-east-2.amazonaws.com/questions/figures/abc.png";

describe("hasFigurePlaceholder", () => {
  it("finds the bare token, which is what the API refuses", () => {
    // assertNoImagePlaceholder tests for the token alone, so a
    // placeholder written without the -N suffix still has to be caught --
    // the API would answer 400 for it.
    expect(hasFigurePlaceholder('<img src="https://img-placeholder">')).toBe(
      true,
    );
    expect(hasFigurePlaceholder('<img src="https://IMG-Placeholder-2">')).toBe(
      true,
    );
  });

  it("is false for content holding only real figures", () => {
    expect(hasFigurePlaceholder(`<img src="${FIGURE}">`)).toBe(false);
    expect(hasFigurePlaceholder("")).toBe(false);
  });
});

describe("figureSlots", () => {
  it("lists placeholders before uploads", () => {
    const text = `<img src="${FIGURE}"><img src="https://img-placeholder-1">`;
    expect(figureSlots(text)).toEqual([
      { token: "https://img-placeholder-1", filled: false },
      { token: FIGURE, filled: true },
    ]);
  });

  it("takes the scheme into the placeholder token", () => {
    // Without it the replacement leaves https:// glued to the front of
    // the real URL.
    expect(figureSlots('<img src="https://img-placeholder-1">')[0].token).toBe(
      "https://img-placeholder-1",
    );
    expect(figureSlots('<img src="img-placeholder-1">')[0].token).toBe(
      "img-placeholder-1",
    );
  });

  it("deduplicates, keeping first appearance order", () => {
    const second = FIGURE.replace("abc", "def");
    const text = `${second} ${FIGURE} ${second}`;
    expect(figureSlots(text).map((s) => s.token)).toEqual([second, FIGURE]);
  });

  it("does not run one figure URL into the next", () => {
    const second = FIGURE.replace("abc", "def");
    const text = `<img src="${FIGURE}"><img src="${second}">`;
    expect(figureSlots(text).map((s) => s.token)).toEqual([FIGURE, second]);
  });

  it("leaves an image from somewhere else alone", () => {
    // "Replace" means uploading a new object and rewriting the URL, which
    // cannot be done to a URL this app does not own.
    expect(figureSlots('<img src="https://example.com/diagram.png">')).toEqual(
      [],
    );
    // Nor one in the bucket but outside the figures prefix: questions/<uuid>.png
    // is a transient Facebook render that facebookPoster deletes.
    expect(
      figureSlots(
        '<img src="https://castor-public-bucket.s3.ap-east-2.amazonaws.com/questions/x.png">',
      ),
    ).toEqual([]);
  });

  it("finds nothing in content with no figures", () => {
    expect(figureSlots("<p>純文字題目</p>")).toEqual([]);
  });
});

describe("replaceFigureToken", () => {
  it("swaps every occurrence of the token", () => {
    const text = "a https://img-placeholder-1 b https://img-placeholder-1 c";
    expect(replaceFigureToken(text, "https://img-placeholder-1", FIGURE)).toBe(
      `a ${FIGURE} b ${FIGURE} c`,
    );
  });

  it("does not corrupt a longer placeholder that starts with the token", () => {
    const text =
      '<img src="https://img-placeholder-1"><img src="https://img-placeholder-10">';
    expect(replaceFigureToken(text, "https://img-placeholder-1", FIGURE)).toBe(
      `<img src="${FIGURE}"><img src="https://img-placeholder-10">`,
    );
  });

  it("swaps an uploaded figure URL, metacharacters and all", () => {
    const next = FIGURE.replace("abc", "def");
    expect(replaceFigureToken(`<img src="${FIGURE}">`, FIGURE, next)).toBe(
      `<img src="${next}">`,
    );
  });

  it("leaves text that does not hold the token unchanged", () => {
    expect(
      replaceFigureToken("<p>無圖</p>", "https://img-placeholder-1", FIGURE),
    ).toBe("<p>無圖</p>");
  });
});
