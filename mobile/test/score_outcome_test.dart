import 'package:castor_mobile/core/score_outcome.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/scoreOutcome.test.ts`.
///
/// The boundary these three states exist for is `score < 10`, which is the
/// rule the backend uses to file a question in 錯題本 (`upsertWrongQuestion`,
/// `backend_new/src/routes/reply.ts`). Anything that treats 「score > 0」 as
/// correct tells a user who got 7 of 10 blanks that they 答對了 and then
/// files it as wrong anyway.
void main() {
  group('scoreOutcome', () {
    test('calls only full marks correct', () {
      expect(scoreOutcome(kFullScore), ScoreOutcome.correct);
      expect(scoreOutcome(9), ScoreOutcome.partial);
      expect(scoreOutcome(9.9), ScoreOutcome.partial);
    });

    test('treats anything earned but short of full as partial', () {
      expect(scoreOutcome(1), ScoreOutcome.partial);
      expect(scoreOutcome(7), ScoreOutcome.partial);
    });

    test('treats nothing earned as wrong', () {
      expect(scoreOutcome(0), ScoreOutcome.wrong);
      // MULTIPLE deducts per wrong position and can go below zero.
      expect(scoreOutcome(-2), ScoreOutcome.wrong);
    });

    test('does not cap above full marks', () {
      expect(scoreOutcome(kFullScore + 1), ScoreOutcome.correct);
    });
  });

  group('combinedOutcome', () {
    test('needs every part of a group right to be correct', () {
      expect(combinedOutcome(const [10, 10, 10]), ScoreOutcome.correct);
      expect(combinedOutcome(const [10, 9]), ScoreOutcome.partial);
    });

    test('reads a group with something right as partial, not wrong', () {
      // The flat 答錯 this replaced hid the half that was fine.
      expect(combinedOutcome(const [10, 0]), ScoreOutcome.partial);
      expect(combinedOutcome(const [3, 0]), ScoreOutcome.partial);
    });

    test('is wrong only when no part earned anything', () {
      expect(combinedOutcome(const [0, 0]), ScoreOutcome.wrong);
      expect(combinedOutcome(const [-1, 0]), ScoreOutcome.wrong);
    });

    test('is wrong for no responses at all', () {
      // A group whose children have not been answered must not read as a
      // correct answer by vacuous truth -- `every` on an empty list is
      // true, which is why the length check comes first.
      expect(combinedOutcome(const []), ScoreOutcome.wrong);
    });

    test('handles a single response, which is how a lone question arrives', () {
      expect(combinedOutcome(const [10]), ScoreOutcome.correct);
      expect(combinedOutcome(const [4]), ScoreOutcome.partial);
      expect(combinedOutcome(const [0]), ScoreOutcome.wrong);
    });
  });
}
