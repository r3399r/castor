library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../core/math_html.dart';
import '../theme/tokens.dart';

/// Renders a question's content: HTML with LaTeX in it.
///
/// The web does this with `dangerouslySetInnerHTML` plus MathJax, inside
/// `MathJaxArea`. The pieces that have to survive the port are the ones
/// QUESTION.md requires authors to use:
///
///  * `<p>`, `<ul>`, `<ol>`, `<sup>`, `<sub>`, inline `style` attributes;
///  * `<table>`, but only for a table that is genuinely a data table --
///    authors are told not to use one for visual alignment, which matters
///    here because a wide table is the one thing that can make a phone
///    scroll sideways;
///  * `<img>` with `max-width:100%`, pointing at the public bucket;
///  * `<u data-blank="31">`, the machine-findable numbered blank;
///  * LaTeX in MathJax's four delimiter pairs.
///
/// And one thing the web does not have: `<mark data-wrong-blank>`, which
/// `markBlanksInPassage` writes to point at the blank a sub-question is
/// asking about.
class QuestionContent extends StatelessWidget {
  const QuestionContent(
    this.html, {
    super.key,
    this.fontSize = SpiritText.reading,
    this.color = SpiritColors.ink,
    this.fontWeight = FontWeight.w500,
  });

  /// The raw content, straight off the API.
  final String? html;

  final double fontSize;
  final Color color;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final source = html;
    if (source == null || source.trim().isEmpty) return const SizedBox.shrink();

    return Html(
      data: markMathForRendering(source),
      // `shrinkWrap`, so the content sizes to its text inside a Column
      // rather than claiming the viewport.
      shrinkWrap: true,
      style: _styles(),
      extensions: [
        TagExtension(
          tagsToExtend: {texTag},
          builder: (context) => _TexSpan(
            tex: decodeTex(context.attributes['x']),
            display: context.attributes['d'] == '1',
            fontSize: fontSize,
            color: color,
          ),
        ),
        TagExtension(
          tagsToExtend: {'img'},
          builder: (context) => _QuestionImage(src: context.attributes['src']),
        ),
      ],
      onLinkTap: null,
    );
  }

  Map<String, Style> _styles() => {
    // The body text. `margin: zero` on the last block is the web's
    // `[&>*:last-child]:mb-0` -- without it a question card has a
    // paragraph's worth of empty space under its text.
    'body': Style(
      fontSize: FontSize(fontSize),
      lineHeight: const LineHeight(SpiritText.leadingRelaxed),
      color: color,
      fontWeight: fontWeight,
      margin: Margins.zero,
      padding: HtmlPaddings.zero,
    ),
    'p': Style(margin: Margins.only(bottom: SpiritSpace.x3)),
    'p:last-child': Style(margin: Margins.zero),
    'ul': Style(
      margin: Margins.only(bottom: SpiritSpace.x3, left: SpiritSpace.x4),
    ),
    'ol': Style(
      margin: Margins.only(bottom: SpiritSpace.x3, left: SpiritSpace.x4),
    ),
    'li': Style(margin: Margins.only(bottom: SpiritSpace.x1)),
    // A numbered blank. Underlined, as authored, and given a little
    // breathing room so the number inside it is legible at body size.
    'u': Style(
      textDecoration: TextDecoration.underline,
      textDecorationColor: SpiritColors.muted,
    ),
    // The blank a sub-question is asking about. Gold rather than the
    // browser default yellow, which would be the one saturated colour
    // on the screen.
    'mark': Style(
      backgroundColor: SpiritColors.goldSoft,
      color: SpiritColors.goldInk,
      fontWeight: FontWeight.w700,
    ),
    'table': Style(
      border: Border.all(color: SpiritColors.line),
      margin: Margins.only(bottom: SpiritSpace.x3),
    ),
    'th': Style(
      backgroundColor: SpiritColors.mist,
      padding: HtmlPaddings.all(SpiritSpace.x2),
      border: Border.all(color: SpiritColors.line),
      fontWeight: FontWeight.w700,
    ),
    'td': Style(
      padding: HtmlPaddings.all(SpiritSpace.x2),
      border: Border.all(color: SpiritColors.line),
    ),
    'sup': Style(fontSize: FontSize(fontSize * 0.7)),
    'sub': Style(fontSize: FontSize(fontSize * 0.7)),
  };
}

/// One formula.
///
/// `Math.tex` with `mathStyle: display` for a display formula and `text` for
/// an inline one, which is the same distinction MathJax draws between
/// `$...$` and `$$...$$`: it decides whether a fraction is set full-size and
/// whether limits sit above and below an operator or beside it.
///
/// On a TeX it cannot parse, this draws the source between its delimiters
/// rather than an error box. A question with one bad formula is still worth
/// answering, and the user can read `\frac{1}{2}` if they have to -- the
/// alternative, an exception from inside a build method, takes the whole
/// screen down.
class _TexSpan extends StatelessWidget {
  const _TexSpan({
    required this.tex,
    required this.display,
    required this.fontSize,
    required this.color,
  });

  final String? tex;
  final bool display;
  final double fontSize;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final source = tex;
    if (source == null) return const SizedBox.shrink();

    final style = TextStyle(fontSize: fontSize, color: color);
    final math = Math.tex(
      source,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: style,
      onErrorFallback: (error) => Text(
        display ? '\$\$$source\$\$' : '\$$source\$',
        style: style.copyWith(
          fontFamily: 'monospace',
          color: SpiritColors.muted,
        ),
      ),
    );

    if (!display) return math;
    // A display formula is its own line, centred, the way MathJax sets one.
    // Scrollable because a long derivation is wider than a phone and
    // shrinking it to fit would make it unreadable -- sideways scroll on
    // one element is better than on the page.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SpiritSpace.x2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: math,
      ),
    );
  }
}

/// A figure in a question.
///
/// The authored markup is `<img src="..." style="max-width:100%"/>`, and
/// `max-width:100%` is the whole of the sizing instruction. Here that means:
/// never wider than the column, keep the aspect ratio, and never upscale a
/// small diagram to fill the width -- a 200px sketch blown up to 390 is
/// blurry in a way it is not on a desktop, where the column is wider than
/// the image to begin with.
class _QuestionImage extends StatelessWidget {
  const _QuestionImage({required this.src});

  final String? src;

  @override
  Widget build(BuildContext context) {
    final url = src;
    if (url == null || url.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SpiritSpace.x2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(SpiritRadius.image),
        child: CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.contain,
          alignment: Alignment.centerLeft,
          placeholder: (context, _) => const _ImagePlaceholder(),
          // A figure that will not load is said rather than left as a gap:
          // a question can depend entirely on its diagram, and "the picture
          // is missing" is something the user can act on.
          errorWidget: (context, _, _) => const _ImageFailed(),
        ),
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder();

  @override
  Widget build(BuildContext context) => Container(
    height: 120,
    color: SpiritColors.mist,
    alignment: Alignment.center,
    child: const SizedBox(
      width: SpiritSizes.iconMd,
      height: SpiritSizes.iconMd,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  );
}

class _ImageFailed extends StatelessWidget {
  const _ImageFailed();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(SpiritSpace.x3),
    color: SpiritColors.mist,
    child: const Row(
      spacing: SpiritSpace.x2,
      children: [
        Icon(
          Icons.image_not_supported_outlined,
          size: SpiritSizes.iconMd,
          color: SpiritColors.muted,
        ),
        Expanded(
          child: Text(
            '圖片載入失敗',
            style: TextStyle(
              fontSize: SpiritText.small,
              color: SpiritColors.muted,
            ),
          ),
        ),
      ],
    ),
  );
}
