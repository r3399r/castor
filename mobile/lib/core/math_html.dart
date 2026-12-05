/// Splitting question HTML into prose and formulas.
///
/// Question content is HTML with LaTeX inside it, in MathJax's delimiters --
/// `$...$` and `\(...\)` inline, `$$...$$` and `\[...\]` display. The web
/// hands the whole thing to MathJax, which walks the rendered DOM and
/// replaces the delimited runs in place (`MathJaxProvider` declares exactly
/// those four pairs). There is no MathJax here, so the split has to happen
/// before the HTML is parsed, and this is where.
///
/// **Why not a WebView per question.** It would reuse MathJax itself and so
/// could not disagree with the web. It would also put a platform view inside
/// a scroll view for every question on the screen, make text selection and
/// accessibility someone else's, and need the network to render a question
/// the app already has. `flutter_math_fork` draws the formulas natively from
/// the same TeX.
///
/// **Why a tag and not a widget list.** The formulas are *inside* the HTML
/// -- in a table cell, in a list item, mid-sentence. Cutting the string into
/// text and formula pieces would mean parsing the HTML to know where they
/// sit. Rewriting each run into a `<tex>` element instead leaves the HTML
/// structure to the HTML parser, and the renderer gives `<tex>` a widget.
///
/// The payload is base64 so that nothing in the TeX can be read as markup.
/// QUESTION.md already forbids a bare `<` or `>` in a formula (and says why:
/// `$f(-20)<f(1)$` loses everything from the `<` to the next `>` before
/// MathJax ever sees it), but `&`, `"` and `{}` are all legal TeX and all
/// mean something to an HTML parser. Encoding sidesteps every one of them,
/// including in the questions that disobeyed the rule.
library;

import 'dart:convert';

/// One delimiter pair, and whether what it wraps is display maths.
class _Delimiter {
  const _Delimiter(this.open, this.close, {required this.display});

  final String open;
  final String close;
  final bool display;
}

/// In MathJax's own order of preference: the two-character display forms
/// have to be tried before the one-character inline `$`, or `$$x$$` would
/// be read as an empty inline formula followed by stray text.
const _delimiters = <_Delimiter>[
  _Delimiter(r'$$', r'$$', display: true),
  _Delimiter(r'\[', r'\]', display: true),
  _Delimiter(r'\(', r'\)', display: false),
  _Delimiter(r'$', r'$', display: false),
];

/// The element name the renderer gives a widget to.
const String texTag = 'tex';

/// Rewrites every delimited formula in [html] as
/// `<tex d="1" x="BASE64"></tex>`.
///
/// Only outside tags: a `$` inside an attribute value (a price in an
/// `alt`, a `$` in a URL) is left alone, because the delimiters are a
/// convention about text content and treating markup as text is how a
/// rewrite corrupts an attribute.
///
/// An unclosed delimiter is left exactly as it was. MathJax does the same,
/// and the reason matters more than the symmetry: the alternative is to
/// treat the rest of the question as one formula, which turns a stray `$`
/// in the prose into a question whose text has vanished.
String markMathForRendering(String html) {
  final out = StringBuffer();
  var i = 0;
  while (i < html.length) {
    final char = html[i];

    // Inside a tag: copy to the closing `>` without looking at anything.
    if (char == '<') {
      final end = html.indexOf('>', i);
      if (end == -1) {
        out.write(html.substring(i));
        break;
      }
      out.write(html.substring(i, end + 1));
      i = end + 1;
      continue;
    }

    final match = _matchAt(html, i);
    if (match == null) {
      out.write(char);
      i += 1;
      continue;
    }

    final (delimiter, contentStart, contentEnd, next) = match;
    final tex = html.substring(contentStart, contentEnd);
    out.write(
      '<$texTag d="${delimiter.display ? 1 : 0}" '
      'x="${base64Encode(utf8.encode(tex))}"></$texTag>',
    );
    i = next;
  }
  return out.toString();
}

/// If a delimited run starts at [index], where its content is and where the
/// scan resumes.
(_Delimiter, int, int, int)? _matchAt(String html, int index) {
  for (final delimiter in _delimiters) {
    if (!html.startsWith(delimiter.open, index)) continue;
    final contentStart = index + delimiter.open.length;
    final closeAt = html.indexOf(delimiter.close, contentStart);
    if (closeAt == -1) continue;

    // An empty run (`$$`) is not a formula. Skipping it rather than
    // emitting an empty `<tex>` keeps `a $$ b` reading as prose.
    if (closeAt == contentStart) continue;

    // A formula never spans a tag: a `$` in one paragraph pairing with a
    // `$` in the next would swallow the markup between them. MathJax
    // cannot do this because it walks text nodes; here it has to be
    // checked.
    if (html.substring(contentStart, closeAt).contains('<')) continue;

    return (delimiter, contentStart, closeAt, closeAt + delimiter.close.length);
  }
  return null;
}

/// Reads back what [markMathForRendering] wrote.
///
/// Returns null for a `<tex>` whose payload is not decodable, which can only
/// happen if something rewrote the attribute; the renderer then draws
/// nothing rather than a stack trace.
String? decodeTex(String? encoded) {
  if (encoded == null) return null;
  try {
    return utf8.decode(base64Decode(encoded));
  } on Object {
    return null;
  }
}

/// The plain text of some question HTML, for a place that cannot render it.
///
/// A list row, a dialog's one-line summary of which question is being
/// reported, a screen-reader label. Tags go, entities that matter are
/// decoded, and a formula is left as its TeX between its delimiters --
/// which is what a reader would see on paper anyway, and better than
/// dropping it.
String questionPlainText(String? html, {int? maxLength}) {
  if (html == null) return '';
  var text = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'</(p|div|li|tr|h[1-6])>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]*>'), '');
  text = text
      .replaceAll(RegExp(r'&nbsp;|&#160;|&#xa0;', caseSensitive: false), ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (maxLength != null && text.length > maxLength) {
    return '${text.substring(0, maxLength)}…';
  }
  return text;
}
