import 'package:castor_mobile/core/number_format.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/number.test.ts`, plus the date and duration
/// helpers this app has and the web does not need (the web gets them from
/// `Intl` per call site).
///
/// The point of the module is that the format is *pinned*, so the cases
/// assert the rendered string rather than comparing against another
/// formatter -- which would pass however the grouping came out and so would
/// check nothing. `1.250` instead of `1,250` is exactly the failure this is
/// here to stop.
void main() {
  group('formatNumber', () {
    test('groups thousands the way zh-TW does', () {
      expect(formatNumber(1250), '1,250');
      expect(formatNumber(100000), '100,000');
      expect(formatNumber(1000000), '1,000,000');
    });

    test('leaves a number below a thousand alone', () {
      expect(formatNumber(0), '0');
      expect(formatNumber(999), '999');
    });

    test('keeps the sign and the decimal part', () {
      // Points and XP are integers, but prices from GET /info/plans are
      // whatever the server sends, and a negative shows up in a wallet.
      expect(formatNumber(-2500), '-2,500');
      expect(formatNumber(1234.5), '1,234.5');
    });
  });

  group('formatScore', () {
    // The cases that matter are the ones the server actually produces: the
    // backend's calcScore divides without rounding, so a CLOZE of three
    // blanks with two right arrives as 6.666666666666667 and a three-option
    // MULTIPLE with one position wrong as 3.3333333333333335. Printing those
    // raw is the defect this exists to stop.
    test('cuts a partial-credit score to one decimal place', () {
      expect(formatScore(2 / 3 * 10), '6.7');
      expect(formatScore(1 / 3 * 10), '3.3');
      expect(formatScore(5 / 6 * 10), '8.3');
    });

    test('prints a whole score without a decimal part', () {
      expect(formatScore(10), '10');
      expect(formatScore(0), '0');
      expect(formatScore(5), '5');
    });
  });

  group('formatSignedNumber', () {
    test('always carries a sign, because a wallet row is a movement', () {
      expect(formatSignedNumber(1250), '+1,250');
      expect(formatSignedNumber(-1250), '-1,250');
    });

    test('calls zero +0, the way the web does', () {
      // `WalletClient.tsx` writes its sign on `amount >= 0`, so a zero row
      // reads `+0` there too. Not a case the backend produces -- no
      // transaction moves nothing -- but the two halves say the same thing
      // about it.
      expect(formatSignedNumber(0), '+0');
    });
  });

  group('the Taipei date helpers', () {
    // Every timestamp the API sends is UTC, and every date this product
    // shows is Taipei's. The offset is fixed (+08:00, no daylight saving),
    // which is why these can be exact.
    test('shifts an ISO 8601 instant into Taipei before formatting', () {
      // 16:00Z is the next day in Taipei, which is the case a naive
      // formatter gets wrong for exactly the evening hours people practise
      // in.
      expect(formatTaiwanDate('2026-12-04T16:00:00Z'), '2026/12/05');
      expect(formatTaiwanDate('2026-12-04T15:59:00Z'), '2026/12/04');
    });

    test('prints the time to the minute', () {
      expect(formatTaiwanDateTime('2026-12-04T16:00:00Z'), '2026/12/05 00:00');
    });

    test('names the missing value rather than printing an empty cell', () {
      // A donation batch can be paid before its transfer date is filled in,
      // and an empty cell beside 捐款金額 reads as a rendering bug. The
      // month-day form is an axis label, where there is no room to say it.
      expect(formatTaiwanDate(null), '日期待確認');
      expect(formatTaiwanDateTime(null), '時間待確認');
      expect(formatTaiwanMonthDay(null), '');
    });

    test('says the same for a value it cannot parse', () {
      // A hand-written row or a field that changed shape. A placeholder
      // reads better than an exception from inside a build method.
      expect(formatTaiwanDate('not a date'), '日期待確認');
      expect(formatTaiwanDateTime('not a date'), '時間待確認');
    });

    test('prints minutes and seconds past a minute', () {
      expect(formatDuration(95000), '1 分 35 秒');
      // A whole number of minutes drops the seconds rather than printing
      // 「2 分 0 秒」.
      expect(formatDuration(120000), '2 分');
    });

    test('prints a dash without a measurement', () {
      // A reply filed before durationMs was sent carries null, which is not
      // the same as having taken no time -- and 0 秒 would claim it was.
      expect(formatDuration(null), '--');
      expect(formatDuration(0), '--');
    });
  });

  test('formatPercent rounds to a whole percent', () {
    expect(formatPercent(0.666), '67%');
    expect(formatPercent(0), '0%');
    expect(formatPercent(1), '100%');
  });
}
