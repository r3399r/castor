/// Helpers for the numbered blanks of a 文意選填／篇章結構 passage.
///
/// Ported from `webapp/lib/questionBlank.ts`, including the two patterns
/// whose strictness is the point.
///
/// Two authoring forms exist. New questions are a single CLOZE: the passage
/// is the question, and `answer` holds one character per blank -- those use
/// [blankNumbersFromPassage] to label the answer rows. Questions extracted
/// before CLOZE existed are a GROUP whose children are the blanks, and the
/// two older helpers serve those. Nothing migrates the old ones, so both
/// paths stay live.
///
/// On the GROUP form: sub-questions carry no question text of their own. By
/// the authoring rules (QUESTION.md, 題組格式) the passage and the shared
/// option list live on the GROUP, each numbered blank becomes one child, and
/// the child's content is just the blank's number. Rendered as-is, such a
/// child shows a bare "31" and nothing else -- the reader has to go back up
/// and hunt for the 31st blank to find out what the question even was.
library;

final _tag = RegExp(r'<[^>]*>');
final _nbsp = RegExp(r'&nbsp;|&#160;|&#xa0;', caseSensitive: false);
final _whitespace = RegExp(r'\s+');

String _stripTags(String html) => html.replaceAll(_tag, '');
String _decodeSpaces(String text) => text.replaceAll(_nbsp, ' ');

/// Deliberately strict: the whole content has to be the number, so a real
/// question that merely starts with a digit ("3 的倍數有幾個？") is not
/// mistaken for a blank marker. 第N題／N格 and a trailing separator are
/// allowed because hand-entered questions use them. Capped at three digits
/// -- no paper numbers its blanks past 999, and a longer run of digits is
/// far more likely to be a year or a quantity that is the answer itself.
final _numberOnly = RegExp(r'^第?\s*(\d{1,3})\s*(?:題|格)?\s*[.、．:：]?$');

/// The blank number a sub-question stands for, or null when its content is
/// a real question and should be rendered normally.
int? blankNumberFromContent(String? html) {
  if (html == null || html.isEmpty) return null;
  final text = _decodeSpaces(
    _stripTags(html),
  ).replaceAll(_whitespace, ' ').trim();
  final match = _numberOnly.firstMatch(text);
  if (match == null) return null;
  final n = int.parse(match.group(1)!);
  return n > 0 ? n : null;
}

// A blank is authored as `<u data-blank="31">&nbsp;&nbsp;31&nbsp;&nbsp;</u>`
// (QUESTION.md, 題組格式) -- data-blank is what makes it machine-findable,
// and it says "this is blank 31" rather than leaving us to guess from an
// underlined number.
//
// Questions extracted before that rule existed have no attribute, so a <u>
// holding nothing but the number counts too. Anchoring on the whole element
// content keeps 1 from matching inside 11, and an underlined number in the
// middle of a sentence is not mistaken for a blank.
//
// Spellings outside <u> -- （31）, __31__, 31. -- are deliberately not
// matched: a number in brackets appears in ordinary prose, and a highlight
// on the wrong word is worse than no highlight.
final _uElement = RegExp(r'<u\b([^>]*)>([\s\S]*?)</u>', caseSensitive: false);
final _dataBlank = RegExp(
  r'''\bdata-blank\s*=\s*["']?(\d{1,3})["']?''',
  caseSensitive: false,
);
final _digitsOnly = RegExp(
  r'^(?:&nbsp;|&#160;|&#xa0;|\s)*(\d{1,3})(?:&nbsp;|&#160;|&#xa0;|\s)*$',
  caseSensitive: false,
);

int? _blankNumberOfElement(String attrs, String inner) {
  final attr = _dataBlank.firstMatch(attrs);
  if (attr != null) return int.parse(attr.group(1)!);
  final digits = _digitsOnly.firstMatch(inner);
  return digits == null ? null : int.parse(digits.group(1)!);
}

/// The blank numbers a CLOZE passage carries, in the order they appear.
///
/// A CLOZE's answer rows are labelled from this rather than counted 1..n,
/// so each row shows the same number the article does -- the paper's own
/// 31, 32, ... Without it the article says 31 while the answer area says 1
/// and the reader has to translate between the two while answering.
///
/// The numbers need not start at 1, be contiguous, or ascend: the answer
/// string is positional, so these are labels only. What does matter is that
/// the count matches the answer length, since label i is attached to row i
/// -- callers must check that and fall back to 1..n if it does not hold.
///
/// Deliberately **not** the lenient `<u>`-based matching above. For a CLOZE
/// the server guarantees the shape -- POST/PUT /question reject a passage
/// whose data-blank count doesn't equal `answer.length` -- so this reads
/// exactly what the server counted, with the same pattern, and nothing
/// else. Matching `<u>` elements here instead would break row alignment two
/// ways: an ordinary underlined number in the prose ("in the `<u>50</u>s")
/// would be picked up as a blank and shift every later row's label by one,
/// and a data-blank on something other than a `<u>` would be counted by the
/// server but missed here. Either way the Nth row ends up labelled with a
/// number that is not the Nth blank, which is worse than no numbering at
/// all -- the user would be answering blank 32 in a row labelled 50.
List<int> blankNumbersFromPassage(String? html) {
  if (html == null || html.isEmpty) return const [];
  return _dataBlank
      .allMatches(html)
      .map((match) => int.parse(match.group(1)!))
      .toList();
}

/// The result of [markBlanksInPassage].
class MarkedPassage {
  const MarkedPassage(this.html, this.marked);

  final String html;

  /// Which of the wanted numbers were actually found, so a caller can fall
  /// back to printing the number for the ones that were not.
  final Set<int> marked;
}

/// Wraps each wanted blank in a `<mark>` carrying `data-wrong-blank`.
///
/// The webapp wraps them in a CSS-module class; here the renderer styles
/// `mark[data-wrong-blank]` instead (see `widgets/question_content.dart`),
/// because there are no class names to interpolate and because a tag the
/// renderer knows is harder to get wrong than a string.
///
/// The passage side is best-effort by design. The prompt now requires every
/// numbered blank to carry data-blank, but the model can still disobey it
/// and nothing re-extracts the questions that predate the rule, so a blank
/// that cannot be located leaves the sub-question rendering as it did
/// before.
MarkedPassage markBlanksInPassage(String html, Iterable<int> wanted) {
  final want = wanted.toSet();
  final marked = <int>{};
  if (want.isEmpty) return MarkedPassage(html, marked);

  final out = html.replaceAllMapped(_uElement, (match) {
    final whole = match.group(0)!;
    final n = _blankNumberOfElement(match.group(1)!, match.group(2)!);
    if (n == null || !want.contains(n)) return whole;
    marked.add(n);
    return '<mark data-wrong-blank="$n">$whole</mark>';
  });

  return MarkedPassage(out, marked);
}
