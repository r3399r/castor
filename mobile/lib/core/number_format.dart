/// Number and date formatting, as a user should read it.
///
/// Ported from `webapp/lib/number.ts` and the date helper in
/// `webapp/lib/subscription.ts`.
///
/// **No `package:intl`.** The webapp pins the locale (`toLocaleString('zh-TW')`,
/// `Intl.DateTimeFormat('zh-TW', { timeZone: 'Asia/Taipei' })`) rather than
/// following the reader's, so the same build cannot render `1,250` for one
/// user and `1.250` for another. Pinning it means the only two formats
/// needed are a thousands separator and `yyyy/MM/dd` in Taipei, both of
/// which are a few lines -- and `intl`'s locale data is a megabyte to get
/// behaviour that is then overridden anyway.
library;

/// Thousands separators for a number shown to a user.
///
/// Only for numbers that are read as quantities. Not for a form field's
/// value, an id, a year, or an index like `第 3 題`.
String formatNumber(num value) {
  final negative = value < 0;
  final absolute = value.abs();

  // Three fraction digits at most and no trailing zeros, which is what
  // `toLocaleString('zh-TW')` does by default. Points, XP and prices are all
  // integers, so this branch is for the one caller that is not: a figure
  // computed for display. Rounding a fraction away silently -- which an
  // earlier version did -- turns 1,234.5 into 1,235 in a place where the
  // half is the interesting part.
  var digits = absolute is int
      ? absolute.toString()
      : absolute.toStringAsFixed(3);
  if (digits.contains('.')) {
    digits = digits.replaceFirst(RegExp(r'0+$'), '');
    digits = digits.replaceFirst(RegExp(r'\.$'), '');
  }

  // Grouped over the integer part alone. Counting every character would
  // measure the groups from the last decimal digit instead of the last whole
  // one, so 1234.5 would come out `1,2,34.5`.
  final dot = digits.indexOf('.');
  final whole = dot == -1 ? digits : digits.substring(0, dot);
  final fraction = dot == -1 ? '' : digits.substring(dot);

  final buffer = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buffer.write(',');
    buffer.write(whole[i]);
  }
  return '${negative ? '-' : ''}$buffer$fraction';
}

/// A 0-10 answer score, as a user should read it.
///
/// The server sends it unrounded on purpose: MULTIPLE deducts per wrong
/// position and CLOZE credits per correct blank, so three blanks with two
/// right is literally 6.666666666666667. Rounded here rather than at the
/// source because the raw value also feeds `user_concept_stat` and
/// `question.scoring_total`, where the precision is load-bearing -- this is
/// a display concern only.
///
/// One decimal place, and a trailing `.0` is dropped: a full-mark answer
/// reads `10`, not `10.0`. No thousands separator, unlike [formatNumber] --
/// the range is 0-10.
String formatScore(double score) {
  final rounded = (score * 10).round() / 10;
  return rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toStringAsFixed(1);
}

/// A signed points delta, the way the wallet prints one: `+1,250`, `-100`.
String formatSignedNumber(int value) =>
    value >= 0 ? '+${formatNumber(value)}' : formatNumber(value);

/// Taipei time is UTC+8 all year -- Taiwan has had no daylight saving since
/// 1979, so a fixed offset is the whole of the rule rather than a
/// simplification of it.
const _taipeiOffset = Duration(hours: 8);

DateTime? _parse(String value) {
  // The API sends ISO 8601. A string it cannot parse is a row written by
  // hand or a field that changed shape, and both read better as a visible
  // placeholder than as an exception from inside a build method.
  return DateTime.tryParse(value)?.toUtc().add(_taipeiOffset);
}

/// Today, in Taipei, as a date with no time of day.
///
/// The analysis screen's heatmap and the progress curve's range cutoff are
/// both 「the last N days」, and both have to count days the way the server
/// stamped them -- in Taipei. Read off the device's own clock, a user in
/// another zone would see a late-night session land in the wrong square, and
/// the cutoff would be a day out.
DateTime taipeiToday() {
  final now = DateTime.now().toUtc().add(_taipeiOffset);
  return DateTime(now.year, now.month, now.day);
}

/// `2026/12/05`, in Taipei, matching `formatTaiwanDate` in the webapp.
String formatTaiwanDate(String? value) {
  if (value == null) return '日期待確認';
  final date = _parse(value);
  if (date == null) return '日期待確認';
  return '${date.year}/${_two(date.month)}/${_two(date.day)}';
}

/// `2026/12/05 14:30`, for a timestamp where the time of day matters -- a
/// payment, a reply batch, a point transaction.
String formatTaiwanDateTime(String? value) {
  if (value == null) return '時間待確認';
  final date = _parse(value);
  if (date == null) return '時間待確認';
  return '${date.year}/${_two(date.month)}/${_two(date.day)} '
      '${_two(date.hour)}:${_two(date.minute)}';
}

/// `12/05`, for an axis label or a dense list where the year is implied.
String formatTaiwanMonthDay(String? value) {
  if (value == null) return '';
  final date = _parse(value);
  if (date == null) return '';
  return '${_two(date.month)}/${_two(date.day)}';
}

/// How long ago, in the coarse words a review list wants: `今天`, `3 天前`.
///
/// Used by the forgetting-risk list, where the exact hour says nothing and
/// the number of days is the whole point.
String formatDaysAgo(String? value) {
  if (value == null) return '尚未練習';
  final date = _parse(value);
  if (date == null) return '尚未練習';
  final now = DateTime.now().toUtc().add(_taipeiOffset);
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(date.year, date.month, date.day)).inDays;
  if (days <= 0) return '今天';
  if (days == 1) return '昨天';
  return '$days 天前';
}

String _two(int value) => value.toString().padLeft(2, '0');

/// A duration in milliseconds as the analysis screens print one.
///
/// Seconds under a minute, `m分s秒` above it. The median reply times the
/// API sends are in the seconds-to-minutes range, so nothing here handles
/// hours.
String formatDuration(int? milliseconds) {
  if (milliseconds == null || milliseconds <= 0) return '--';
  final seconds = (milliseconds / 1000).round();
  if (seconds < 60) return '$seconds 秒';
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  return remainder == 0 ? '$minutes 分' : '$minutes 分 $remainder 秒';
}

/// A whole-number percentage, for a mastery figure or a share of a total.
String formatPercent(double ratio) => '${(ratio * 100).round()}%';
