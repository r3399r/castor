import 'package:castor_mobile/core/question_blank.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/questionBlank.test.ts`.
///
/// Both authoring forms of a 文意選填／篇章結構 passage are live and nothing
/// migrates the older one, so these cover the strictness that keeps them
/// apart: the CLOZE side reads only `data-blank`, because the server counted
/// the blanks with the same pattern, while the legacy GROUP side is allowed
/// to guess from a bare `<u>31</u>`.
void main() {
  group('blankNumberFromContent', () {
    test(
      'recognises a sub-question whose whole content is the blank number',
      () {
        expect(blankNumberFromContent('31'), 31);
        expect(blankNumberFromContent('<p>31</p>'), 31);
        expect(blankNumberFromContent('<p><strong>7</strong></p>'), 7);
      },
    );

    test('accepts the hand-entered spellings', () {
      expect(blankNumberFromContent('第 31 題'), 31);
      expect(blankNumberFromContent('第31題'), 31);
      expect(blankNumberFromContent('31 格'), 31);
      expect(blankNumberFromContent('31.'), 31);
      expect(blankNumberFromContent('31、'), 31);
      expect(blankNumberFromContent('31：'), 31);
    });

    test('reads the HTML entities an extracted passage carries', () {
      expect(blankNumberFromContent('&nbsp;&nbsp;31&nbsp;'), 31);
      expect(blankNumberFromContent('&#160;31&#xa0;'), 31);
    });

    test('refuses a real question that merely starts with a digit', () {
      // The whole point of anchoring the pattern: this is a question, and
      // rendering it as 「blank 3」 would hide what was being asked.
      expect(blankNumberFromContent('3 的倍數有幾個？'), isNull);
      expect(blankNumberFromContent('<p>31 與 32 的和是多少？</p>'), isNull);
    });

    test('refuses a run of digits too long to be a blank number', () {
      // 1949 is a year or a quantity; no paper numbers its blanks past 999.
      expect(blankNumberFromContent('1949'), isNull);
      expect(blankNumberFromContent('999'), 999);
    });

    test('refuses zero and nothing', () {
      expect(blankNumberFromContent('0'), isNull);
      expect(blankNumberFromContent(''), isNull);
      expect(blankNumberFromContent(null), isNull);
      expect(blankNumberFromContent('<p></p>'), isNull);
    });
  });

  group('blankNumbersFromPassage', () {
    test('lists the data-blank numbers in the order the passage has them', () {
      const html =
          '<p>A <u data-blank="31">　</u> B <u data-blank="32">　</u> '
          'C <u data-blank="33">　</u></p>';
      expect(blankNumbersFromPassage(html), [31, 32, 33]);
    });

    test('reads the attribute however it is quoted', () {
      expect(
        blankNumbersFromPassage("<u data-blank='4'>x</u><u data-blank=5>y</u>"),
        [4, 5],
      );
    });

    test('keeps numbers that neither start at 1 nor ascend', () {
      // These are labels for positional rows, not a sequence: the count is
      // what has to match the answer length, not the order.
      expect(
        blankNumbersFromPassage(
          '<u data-blank="40">a</u><u data-blank="39">b</u>',
        ),
        [40, 39],
      );
    });

    test('ignores an underlined number that carries no data-blank', () {
      // A CLOZE's rows are labelled from this, so picking up 「in the 50s」
      // would shift every later row's label by one -- the user would be
      // answering blank 32 in a row labelled 50.
      expect(blankNumbersFromPassage('<p>in the <u>50</u>s</p>'), isEmpty);
    });

    test('has nothing to say about an empty passage', () {
      expect(blankNumbersFromPassage(''), isEmpty);
      expect(blankNumbersFromPassage(null), isEmpty);
      expect(blankNumbersFromPassage('<p>no blanks here</p>'), isEmpty);
    });
  });

  group('markBlanksInPassage', () {
    const passage =
        '<p>A <u data-blank="31">　31　</u> B <u data-blank="32">　32　</u></p>';

    test('wraps the wanted blank and reports it as marked', () {
      final result = markBlanksInPassage(passage, const [31]);
      // A `<mark>` carrying the number, not a CSS class: there are no class
      // names to interpolate here, and the renderer styles
      // `mark[data-wrong-blank]`.
      expect(result.html, contains('<mark data-wrong-blank="31">'));
      expect(result.marked, {31});
    });

    test('leaves the blanks nobody asked for untouched', () {
      final result = markBlanksInPassage(passage, const [31]);
      expect(result.html, contains('<u data-blank="32">　32　</u>'));
      expect('<mark'.allMatches(result.html), hasLength(1));
    });

    test('returns the passage unchanged when nothing is wanted', () {
      final result = markBlanksInPassage(passage, const []);
      expect(result.html, passage);
      expect(result.marked, isEmpty);
    });

    test('reports back which wanted blanks it could not find', () {
      // Best-effort by design: a blank it cannot locate leaves the
      // sub-question rendering as it did before, so the caller needs to know
      // rather than assume the highlight landed.
      final result = markBlanksInPassage(passage, const [31, 99]);
      expect(result.marked, {31});
      expect(result.marked.contains(99), isFalse);
    });

    test('still finds a legacy blank that is a bare underlined number', () {
      // Questions extracted before the data-blank rule have no attribute.
      final result = markBlanksInPassage(
        '<p>A <u>&nbsp;31&nbsp;</u> B</p>',
        const [31],
      );
      expect(result.marked, {31});
      expect(result.html, contains('data-wrong-blank="31"'));
    });

    test('leaves an underlined phrase that is not a number alone', () {
      // Emphasis in the prose, not a blank -- the legacy matcher only gets
      // to guess when the element holds nothing but digits.
      const prose = '<p>the <u>most</u> important</p>';
      final result = markBlanksInPassage(prose, const [31]);
      expect(result.marked, isEmpty);
      expect(result.html, prose);
    });

    test('does not let 1 match inside 11', () {
      final result = markBlanksInPassage('<u data-blank="11">x</u>', const [1]);
      expect(result.marked, isEmpty);
    });

    test('marks every occurrence of a blank that appears twice', () {
      const twice = '<u data-blank="31">a</u><u data-blank="31">b</u>';
      final result = markBlanksInPassage(twice, const [31]);
      expect('<mark'.allMatches(result.html), hasLength(2));
    });
  });
}
