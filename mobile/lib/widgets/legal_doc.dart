library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/tokens.dart';
import 'app_shell.dart';
import 'ui.dart';

/// The frame the three document screens share: contact, terms, privacy.
///
/// Ported from `webapp/components/legal/LegalPage.tsx` and
/// `legal.module.css`. It exists for the same reason: so those three files
/// hold nothing but their own words. They are the screens most likely to be
/// edited by someone who is not thinking about layout -- a clause gets added
/// the week it becomes true -- and a copy of the header, the footer and the
/// prose markup in each one is three places for that edit to go wrong.
///
/// [LegalVariant] is the whole difference between them. `clauses` numbers
/// the sections and prints a table of contents, because a numbered clause is
/// what a user quotes back (第 6 條說…) and what a reply can point at.
/// `plain` is for the contact screen, where numbering would dress up six
/// short answers as a legal instrument.

enum LegalVariant { clauses, plain }

/// A run of text inside a paragraph.
///
/// Four kinds, which is all the three documents use: plain text, bold text,
/// a link to another screen in this app, and a link out to the web. The web
/// versions are JSX, so they can nest anything; keeping this closed means a
/// clause cannot quietly grow markup the renderer does not handle.
sealed class Inline {
  const Inline();
}

class T extends Inline {
  const T(this.text);
  final String text;
}

class B extends Inline {
  const B(this.text);
  final String text;
}

/// A link to one of this app's own screens.
class L extends Inline {
  const L(this.text, this.path);
  final String text;
  final String path;
}

/// A link out of the app -- the support form, or a page only the web has.
class X extends Inline {
  const X(this.text, this.url);
  final String text;
  final String url;
}

/// A block inside a clause.
sealed class Block {
  const Block();
}

/// One paragraph.
class P extends Block {
  const P(this.runs);

  final List<Inline> runs;
}

/// A bulleted list. Each item is its own run list, so an item can carry a
/// link or a bold lead-in -- several of them do.
class Bullets extends Block {
  const Bullets(this.items);
  final List<List<Inline>> items;
}

/// A definition list: `<dl>` with a `<dt>` and a `<dd>`.
///
/// Three clauses use this shape -- the two plan kinds, the five categories
/// of collected data, and the four processors -- and in each the term is the
/// thing a reader scans for.
class Terms extends Block {
  const Terms(this.entries);
  final List<({String term, List<Inline> body})> entries;
}

/// `.note`: a clause the reader should not skim past, in the gold tone.
class Note extends Block {
  const Note(this.blocks);
  final List<Block> blocks;
}

/// The contact screen's grid of things a user can do without writing in.
class SelfServe extends Block {
  const SelfServe(this.items);
  final List<({String title, String subtitle, String path})> items;
}

/// A primary action inside a clause -- the contact form's button.
///
/// Not named `Action`: Flutter's own `Action` is exported by
/// `widgets.dart`, so that name makes every screen using this DSL import
/// one of the two with a prefix.
class Cta extends Block {
  const Cta(this.label, this.url);
  final String label;
  final String url;
}

class LegalSection {
  const LegalSection({required this.heading, required this.blocks});

  final String heading;
  final List<Block> blocks;
}

/// Renders one of the three documents.
class LegalDocument extends StatelessWidget {
  const LegalDocument({
    super.key,
    required this.title,
    required this.lastUpdated,
    required this.sections,
    this.lead,
    this.variant = LegalVariant.clauses,
  });

  final String title;

  /// Shown as given, so the screen never implies an accuracy it lacks.
  final String lastUpdated;

  final List<LegalSection> sections;
  final List<Inline>? lead;
  final LegalVariant variant;

  bool get _numbered => variant == LegalVariant.clauses;

  @override
  Widget build(BuildContext context) => AppShell(
    child: PageBody(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x6,
        children: [
          PageHeading(title: title),
          Text(
            '最後更新：$lastUpdated',
            style: const TextStyle(
              fontSize: SpiritText.caption,
              color: SpiritColors.muted,
            ),
          ),
          if (lead != null)
            Container(
              padding: const EdgeInsets.all(SpiritSpace.x4),
              decoration: BoxDecoration(
                color: SpiritColors.paper,
                borderRadius: BorderRadius.circular(SpiritRadius.surface),
                border: Border.all(color: SpiritColors.line),
              ),
              child: _Runs(lead!, bold: true),
            ),
          // The web prints a table of contents whose entries are
          // `#anchor` links. There are no anchors to scroll to here, so
          // it is a numbered list of the headings -- still useful,
          // because it is how a reader finds out that 第 7 條 is the
          // donation clause without scrolling the whole document.
          if (_numbered) _Contents(sections: sections),
          for (var i = 0; i < sections.length; i++)
            _Section(number: _numbered ? i + 1 : null, section: sections[i]),
        ],
      ),
    ),
  );
}

class _Contents extends StatelessWidget {
  const _Contents({required this.sections});

  final List<LegalSection> sections;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(SpiritSpace.x4),
    decoration: BoxDecoration(
      color: SpiritColors.mist,
      borderRadius: BorderRadius.circular(SpiritRadius.surface),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x2,
      children: [
        const Text(
          '本頁內容',
          style: TextStyle(
            fontSize: SpiritText.label,
            fontWeight: FontWeight.w700,
            color: SpiritColors.canopy,
          ),
        ),
        for (var i = 0; i < sections.length; i++)
          Text(
            '${i + 1}. ${sections[i].heading}',
            style: const TextStyle(
              fontSize: SpiritText.small,
              height: SpiritText.leadingRelaxed,
              color: SpiritColors.inkSoft,
            ),
          ),
      ],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.number, required this.section});

  final int? number;
  final LegalSection section;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x3,
    children: [
      Text(
        number == null ? section.heading : '$number. ${section.heading}',
        style: const TextStyle(
          fontSize: SpiritText.heading,
          fontWeight: FontWeight.w700,
          height: SpiritText.leadingSnug,
          color: SpiritColors.canopy,
        ),
      ),
      for (final block in section.blocks) _BlockView(block),
    ],
  );
}

class _BlockView extends StatelessWidget {
  const _BlockView(this.block);

  final Block block;

  @override
  Widget build(BuildContext context) => switch (block) {
    P(runs: final runs) => _Runs(runs),
    Bullets(items: final items) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x2,
      children: [
        for (final item in items)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x2,
            children: [
              const Padding(padding: EdgeInsets.only(top: 7), child: _Dot()),
              Expanded(child: _Runs(item)),
            ],
          ),
      ],
    ),
    Terms(entries: final entries) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x3,
      children: [
        for (final entry in entries)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(SpiritSpace.x3),
            decoration: BoxDecoration(
              color: SpiritColors.paper,
              borderRadius: BorderRadius.circular(SpiritRadius.control),
              border: Border.all(color: SpiritColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpiritSpace.x1,
              children: [
                Text(
                  entry.term,
                  style: const TextStyle(
                    fontSize: SpiritText.small,
                    fontWeight: FontWeight.w700,
                    color: SpiritColors.canopy,
                  ),
                ),
                _Runs(entry.body),
              ],
            ),
          ),
      ],
    ),
    Note(blocks: final blocks) => NoticeBox(
      tone: NoticeTone.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x2,
        children: [for (final inner in blocks) _BlockView(inner)],
      ),
    ),
    SelfServe(items: final items) => Column(
      spacing: SpiritSpace.x2,
      children: [
        for (final item in items)
          SpiritCard(
            onTap: () => context.go(item.path),
            padding: const EdgeInsets.all(SpiritSpace.x3),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        item.title,
                        style: const TextStyle(
                          fontSize: SpiritText.small,
                          fontWeight: FontWeight.w700,
                          color: SpiritColors.canopy,
                        ),
                      ),
                      Text(
                        item.subtitle,
                        style: const TextStyle(
                          fontSize: SpiritText.caption,
                          height: SpiritText.leadingNormal,
                          color: SpiritColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  size: SpiritSizes.iconMd,
                  color: SpiritColors.muted,
                ),
              ],
            ),
          ),
      ],
    ),
    Cta(label: final label, url: final url) => SpiritButton(
      label: label,
      size: SpiritButtonSize.lg,
      expand: true,
      trailingIcon: Icons.open_in_new,
      onPressed: () =>
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    ),
  };
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Container(
    width: 5,
    height: 5,
    decoration: const BoxDecoration(
      color: SpiritColors.leaf,
      shape: BoxShape.circle,
    ),
  );
}

/// A paragraph of runs, as one selectable, wrapping text.
///
/// `SelectableText.rich` rather than `Text.rich`: these are the screens a
/// user quotes back to us, and being able to copy a clause is the whole
/// point of numbering them.
///
/// Stateful because the links need [TapGestureRecognizer]s, and a
/// recognizer has to be disposed with the widget that created it -- one
/// built inline in `build` leaks a gesture arena entry on every rebuild,
/// which the framework asserts about in debug and quietly accumulates in
/// release.
class _Runs extends StatefulWidget {
  const _Runs(this.runs, {this.bold = false});

  final List<Inline> runs;
  final bool bold;

  @override
  State<_Runs> createState() => _RunsState();
}

class _RunsState extends State<_Runs> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _tap(VoidCallback onTap) {
    final recognizer = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(recognizer);
    return recognizer;
  }

  static const _linkStyle = TextStyle(
    color: SpiritColors.teal,
    fontWeight: FontWeight.w600,
    decoration: TextDecoration.underline,
    decorationColor: SpiritColors.teal,
  );

  @override
  Widget build(BuildContext context) {
    // Rebuilt from scratch each time, so the recognizer list is cleared
    // with it rather than growing.
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();

    final base = TextStyle(
      fontSize: SpiritText.small,
      height: SpiritText.leadingRelaxed,
      fontWeight: widget.bold ? FontWeight.w600 : FontWeight.w400,
      color: widget.bold ? SpiritColors.ink : SpiritColors.inkSoft,
    );

    return SelectableText.rich(
      TextSpan(
        style: base,
        children: [
          for (final run in widget.runs)
            switch (run) {
              T(text: final text) => TextSpan(text: text),
              B(text: final text) => TextSpan(
                text: text,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: SpiritColors.ink,
                ),
              ),
              L(text: final text, path: final path) => TextSpan(
                text: text,
                style: _linkStyle,
                recognizer: _tap(() => context.go(path)),
              ),
              X(text: final text, url: final url) => TextSpan(
                text: text,
                style: _linkStyle,
                recognizer: _tap(
                  () => launchUrl(
                    Uri.parse(url),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
              ),
            },
        ],
      ),
    );
  }
}
