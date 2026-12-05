import 'package:castor_mobile/core/answer_display.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/answerDisplay.test.ts`.
///
/// The `answer` column is written for scoring, so every case here is a
/// storage format that used to be printed at the user verbatim: an `OXOOO`
/// mask in the 作答記錄, a `901` string in the result box. null means 「the
/// stored value already reads as the user's answer」, which the caller
/// renders the way it always did -- it is not an error state.
void main() {
  group('readableAnswer', () {
    test('says nothing for an answer that was never given', () {
      expect(readableAnswer('SINGLE', null, 'A|B'), isNull);
      expect(readableAnswer('SINGLE', '', 'A|B'), isNull);
    });

    test(
      'leaves SINGLE alone, because the stored value is the chosen label',
      () {
        // Some older rows hold markup here that the caller still renders as
        // HTML, so this must not be turned into text.
        expect(readableAnswer('SINGLE', '<em>A</em>', 'A|B'), isNull);
      },
    );

    test('reads TRUE_FALSE as 是 / 非', () {
      expect(readableAnswer('TRUE_FALSE', 'True', null), '是');
      expect(readableAnswer('TRUE_FALSE', 'False', null), '非');
    });

    test('declines to guess at a TRUE_FALSE value it does not recognise', () {
      // '1' or 'true' would be a row written by something other than this
      // product; printing 是 for it would be inventing the user's answer.
      expect(readableAnswer('TRUE_FALSE', 'true', null), isNull);
      expect(readableAnswer('TRUE_FALSE', '1', null), isNull);
    });

    group('MULTIPLE', () {
      test('names the options the O positions point at', () {
        expect(readableAnswer('MULTIPLE', 'OXOOO', 'A|B|C|D|E'), 'A、C、D、E');
        expect(readableAnswer('MULTIPLE', 'XOXOX', 'A|B|C|D|E'), 'B、D');
      });

      test(
        'falls back to the position number when the options are missing',
        () {
          expect(readableAnswer('MULTIPLE', 'OXO', null), '第 1 項、第 3 項');
        },
      );

      test('falls back for position 0 of an empty options column too', () {
        // `''.split('|')` is `['']`, not `[]`, so the first position has a
        // label -- an empty one. Without the explicit emptiness test this
        // rendered as `、第 3 項`, a list starting with nothing.
        expect(readableAnswer('MULTIPLE', 'OXO', ''), '第 1 項、第 3 項');
      });

      test(
        'falls back per position when the mask is longer than the options',
        () {
          // A row whose option list was edited after the answer was stored.
          expect(readableAnswer('MULTIPLE', 'OOO', 'A|B'), 'A、B、第 3 項');
        },
      );

      test('says so explicitly when nothing was selected', () {
        // Rather than the empty string, which reads as a rendering bug.
        expect(readableAnswer('MULTIPLE', 'XXXXX', 'A|B|C|D|E'), '未選任何選項');
      });
    });

    group('FILL and CLOZE', () {
      test('lists one character per blank, in blank order', () {
        expect(readableAnswer('FILL', '901', '0|1|2|3|4|5|6|7|8|9'), '9、0、1');
        expect(readableAnswer('CLOZE', 'CGA', 'A|B|C|D|E|F|G'), 'C、G、A');
      });

      test('marks a blank left alone rather than printing the placeholder', () {
        // The input pads untouched blanks instead of shortening the string,
        // because the string's length is what says how many blanks there
        // are -- see the FILL/CLOZE branch of the practice screen's answer
        // input, which pads with '@'.
        expect(readableAnswer('CLOZE', 'C_A', 'A|B|C'), 'C、－、A');
        expect(readableAnswer('CLOZE', '@@@', 'A|B|C'), '－、－、－');
      });

      test('shows the characters as they are when there are no options', () {
        // FILL answers are not always drawn from an option list.
        expect(readableAnswer('FILL', '42', null), '4、2');
      });
    });

    test('says nothing for a type it has no format for', () {
      expect(readableAnswer('GROUP', 'anything', 'A|B'), isNull);
      expect(readableAnswer(null, 'anything', 'A|B'), isNull);
    });
  });

  group('questionTypeLabel', () {
    test('names the six types the backend validates against', () {
      expect(questionTypeLabel('SINGLE'), '單選題');
      expect(questionTypeLabel('MULTIPLE'), '多選題');
      expect(questionTypeLabel('TRUE_FALSE'), '是非題');
      expect(questionTypeLabel('FILL'), '選填題');
      expect(questionTypeLabel('CLOZE'), '填空題');
      expect(questionTypeLabel('GROUP'), '題組');
    });

    test('shows an unknown type as the server spelled it', () {
      // The column is a varchar and the API document says a reader should
      // not assume the six, so an empty chip would hide a real row.
      expect(questionTypeLabel('ESSAY'), 'ESSAY');
    });
  });
}
