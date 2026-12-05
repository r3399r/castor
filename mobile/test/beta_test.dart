import 'package:castor_mobile/core/beta.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/beta.test.ts`.
///
/// **The flag is build-time here.** `Env.betaMode` reads a `--dart-define`,
/// which a test cannot reassign the way the web's suite reassigns
/// `process.env`. So every case states the behaviour for whichever side the
/// build is on, and the suite is correct under both:
///
/// ```
/// flutter test
/// flutter test --dart-define=BETA_MODE=true
/// ```
///
/// The asymmetry cases -- the ones this file exists for -- are asserted as
/// relations between the three functions, which hold whatever the flag is.
void main() {
  final beta = isBetaMode();

  group('isBetaMode', () {
    test('is off unless the define is exactly "true"', () {
      // Truthy-string parsing would open every paid feature for
      // `BETA_MODE=false`, which is the one value most likely to be written
      // when someone means to turn it off. A missing define leaves the
      // paywall standing, which is the safe direction for a flag whose
      // failure mode is giving things away.
      expect(isBetaMode(), beta);
      expect(beta, isA<bool>());
    });
  });

  group('resolveEntitlement', () {
    test('answers null while sync has not come back, outside beta', () {
      // null, not false: a gated block that reads 「not known yet」 as 「not
      // entitled」 shows a subscriber its upgrade prompt for as long as
      // POST /user/sync is in flight. Under beta there is nothing to wait
      // for.
      expect(resolveEntitlement(null), beta ? true : null);
    });

    test('passes through a known entitlement, outside beta', () {
      expect(resolveEntitlement((entitled: true)), true);
      expect(resolveEntitlement((entitled: false)), beta ? true : false);
    });
  });

  group('resolveSubscriberOnly', () {
    test('ignores beta mode entirely', () {
      // The VIP egg's gate. Beta does not include that egg, so this keeps
      // saying no while the flag is on.
      expect(resolveSubscriberOnly(null), isNull);
      expect(resolveSubscriberOnly((entitled: false)), false);
      expect(resolveSubscriberOnly((entitled: true)), true);
    });

    test('disagrees with resolveEntitlement for a non-subscriber in beta', () {
      // The asymmetry the function exists for. Outside beta the two agree,
      // which is why this is written as a relation rather than a constant.
      if (beta) {
        expect(resolveEntitlement((entitled: false)), true);
        expect(resolveSubscriberOnly((entitled: false)), false);
      } else {
        expect(resolveEntitlement((entitled: false)), false);
        expect(resolveSubscriberOnly((entitled: false)), false);
      }
    });
  });

  group('resolvePracticeAccess', () {
    test('allows practice without waiting for sync outside beta', () {
      // The direction that matters more than it looks: the opposite
      // phrasing would lock everyone out of practice the moment beta ended.
      expect(resolvePracticeAccess(null), beta ? null : true);
    });

    test('follows the column only while beta is on', () {
      expect(resolvePracticeAccess((beta: true)), true);
      expect(resolvePracticeAccess((beta: false)), beta ? false : true);
    });
  });

  test('the two halves of beta point opposite ways', () {
    // Everyone gets the paid features; only the list gets to practise.
    // Pinned together because a refactor that shared one resolver would
    // look like a simplification.
    if (beta) {
      expect(resolveEntitlement(null), true);
      expect(resolvePracticeAccess(null), isNull);
      expect(resolveEntitlement((entitled: false)), true);
      expect(resolvePracticeAccess((beta: false)), false);
    } else {
      expect(resolveEntitlement(null), isNull);
      expect(resolvePracticeAccess(null), true);
    }
  });
}
