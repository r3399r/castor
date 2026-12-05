import 'package:castor_mobile/core/invest.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/invest.test.ts`.
///
/// What the screen states an investment will earn. The grant itself is
/// `investmentXp` in `backend_new/src/lib/guardianLevel.ts`, and the two
/// have to produce the same integer for the same input or the user is
/// promised one number and given another. The rate cannot differ -- it comes
/// from `GET /api/info/growth` -- but the rounding is written on both sides,
/// so these worked examples are deliberately the same ones the backend's
/// suite uses: 100 -> 110, 5 -> 5, 2,273 -> 2,500.

/// The XP levels a spirit advances at, copied rather than imported.
///
/// `LEVEL_XP_THRESHOLDS` is the server's, and this app has no business
/// holding it -- what it uses are the `nextLevelXp` values the API sends per
/// spirit. These are here only as realistic gaps to test against, so
/// drifting from the server's thresholds would not make this test wrong.
const levelGaps = [2500, 7500, 22500, 67500];

void main() {
  group('investmentXp', () {
    test('adds nothing at a rate of zero', () {
      // A rate of 0 is both 「no paid access」 and 「the rate has not arrived
      // yet」 -- see effectiveBonusPercent.
      expect(investmentXp(100, 0), 100);
      expect(investmentXp(1, 0), 1);
    });

    test('adds the rate', () {
      // The worked example printed on the subscription screen.
      expect(investmentXp(100, 10), 110);
      expect(investmentXp(2500, 10), 2750);
    });

    test('rounds the bonus down, because xp is an integer column', () {
      // 5 at 10% would earn 0.5, which user_guardian.xp cannot hold.
      expect(investmentXp(5, 10), 5);
      expect(investmentXp(9, 10), 9);
      expect(investmentXp(10, 10), 11);
      expect(investmentXp(19, 10), 20);
    });

    test('never loses an XP to rounding', () {
      // Integer arithmetic here rather than `points * 0.1`, for which these
      // inputs land just above or just below the exact answer -- a floor of
      // a value that fell short would state one XP less than the server
      // grants.
      for (final points in const [3, 7, 29, 70, 700, 2050, 7000, 67500]) {
        expect(investmentXp(points, 10), points + points ~/ 10);
      }
    });

    test('holds at a rate the server has never served', () {
      // The rate is the server's to change, and this file must not be the
      // thing that assumes 10. 7% is the awkward case: 100 -> 107, and
      // 14 -> 14 because 0.98 floors away.
      expect(investmentXp(100, 7), 107);
      expect(investmentXp(14, 7), 14);
      expect(investmentXp(15, 7), 16);
      expect(investmentXp(100, 100), 200);
    });
  });

  group('pointsForXp', () {
    test('asks for the full gap at a rate of zero', () {
      expect(pointsForXp(2500, 0), 2500);
      expect(pointsForXp(1, 0), 1);
    });

    test('discounts the gap by the bonus', () {
      // The case the invest cap got wrong: a fresh spirit is 2,500 XP from
      // LV2, and 2,273 points reach it once the 227 XP bonus is counted.
      expect(pointsForXp(2500, 10), 2273);
      expect(investmentXp(2273, 10), 2500);
    });

    test('is the smallest sufficient number of points, at any rate', () {
      // The property, over every XP gap a level can present plus the small
      // numbers where the floor bites hardest. One point fewer has to fall
      // short; the answer itself must not.
      final targets = [1, 2, 9, 10, 11, 12, 20, 21, 99, 100, ...levelGaps];
      for (final rate in const [0, 1, 7, 10, 33, 100]) {
        for (final target in targets) {
          final points = pointsForXp(target, rate);
          expect(investmentXp(points, rate), greaterThanOrEqualTo(target));
          expect(investmentXp(points - 1, rate), lessThan(target));
        }
      }
    });

    test('asks for nothing at or past the target', () {
      // A maxed spirit has no next level, which reaches here as a gap of
      // zero; a negative gap would mean xp already past the threshold.
      expect(pointsForXp(0, 10), 0);
      expect(pointsForXp(-5, 10), 0);
    });
  });

  group('effectiveBonusPercent', () {
    test('is the published rate for a viewer with paid access', () {
      expect(effectiveBonusPercent(true, 10), 10);
      expect(effectiveBonusPercent(true, 7), 7);
    });

    test('is zero without paid access, whatever the rate', () {
      expect(effectiveBonusPercent(false, 10), 0);
    });

    test('is zero while the rate is unknown', () {
      // The point of the function. null is 「not known yet」, and treating it
      // as a plausible 10 is exactly what moving the rate to the server
      // removed -- so it reads as no bonus until the server answers.
      expect(effectiveBonusPercent(true, null), 0);
      expect(effectiveBonusPercent(false, null), 0);
    });

    test('passes a served zero through rather than inventing one', () {
      // A rate of 0 is a thing the server may legitimately serve, and it
      // must not be confused with the unknown case. Both render the same,
      // but only one of them is an answer.
      expect(effectiveBonusPercent(true, 0), 0);
    });
  });
}
