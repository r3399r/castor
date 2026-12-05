import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/generated/models.dart';
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../core/answer_display.dart';
import '../core/beta.dart';
import '../core/number_format.dart';
import '../core/question_blank.dart';
import '../core/question_concept.dart';
import '../core/score_outcome.dart';
import '../core/shared_filters.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/filter_panel.dart';
import '../widgets/question_content.dart';
import '../widgets/question_meta.dart';
import '../widgets/question_report.dart';
import '../widgets/ui.dart';

/// 作答記錄 -- `webapp/app/reply/` (`ReplyTabsClient`, `WrongClient`,
/// `ReplyClient`, `FilterPanel`).
///
/// Two tabs over one filter selection, 錯題本 first. The web notes that this
/// order was taken from the old mobile app; it is kept, so the two halves of
/// the product still open on the same tab.
///
/// **Both tabs stay alive at once**, the way the web keeps both mounted and
/// toggles visibility: switching tabs then refetches nothing and resets no
/// filters, and because both lists watch the same [QueryFilters], changing a
/// filter refreshes the hidden tab too, so its data is already current when
/// the user gets there.
class ReplyPage extends StatefulWidget {
  const ReplyPage({super.key});

  @override
  State<ReplyPage> createState() => _ReplyPageState();
}

enum _Tab { wrong, history }

class _ReplyPageState extends State<ReplyPage> {
  _Tab _tab = _Tab.wrong;
  SharedFilters? _filters;

  // Either tab may be loading whichever one is visible, so the panel
  // disables while either is in flight.
  bool _wrongLoading = true;
  bool _historyLoading = true;

  @override
  void dispose() {
    _filters?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    // Created once a signed-in session exists, because its first act is to
    // fetch the catalogues. Not in `initState`: `AuthGuard` below may well
    // be showing the sign-in card instead of any of this.
    if (_filters == null && auth.user != null) {
      _filters = SharedFilters(auth.api);
    }
    final filters = _filters;

    return AppShell(
      child: AuthGuard(
        child: PageBody(
          child: filters == null
              ? const LoadingState()
              : ListenableBuilder(
                  listenable: filters,
                  builder: (context, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: SpiritSpace.x4,
                    children: [
                      const PageHeading(title: '作答記錄'),
                      SpiritTabs<_Tab>(
                        label: '作答記錄分類',
                        value: _tab,
                        onChanged: (tab) => setState(() => _tab = tab),
                        items: const [
                          (value: _Tab.wrong, label: '錯題本', icon: null),
                          (value: _Tab.history, label: '歷史紀錄', icon: null),
                        ],
                      ),
                      FilterPanel(
                        filters: filters,
                        disabled: _wrongLoading || _historyLoading,
                      ),
                      // `Offstage` rather than a conditional child: both
                      // keep their state, their page number and their
                      // scroll position, which is what makes switching
                      // tabs free. A conditional child would rebuild the
                      // list from page one each time.
                      Offstage(
                        offstage: _tab != _Tab.wrong,
                        child: _WrongList(
                          filters: filters.queryFilters,
                          onLoadingChange: (loading) =>
                              setState(() => _wrongLoading = loading),
                        ),
                      ),
                      Offstage(
                        offstage: _tab != _Tab.history,
                        child: _HistoryList(
                          filters: filters.queryFilters,
                          onLoadingChange: (loading) =>
                              setState(() => _historyLoading = loading),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 歷史紀錄
// ---------------------------------------------------------------------------

class _HistoryList extends StatefulWidget {
  const _HistoryList({required this.filters, required this.onLoadingChange});

  final QueryFilters filters;
  final ValueChanged<bool> onLoadingChange;

  @override
  State<_HistoryList> createState() => _HistoryListState();
}

class _HistoryListState extends State<_HistoryList> {
  GetApiReplyResponse? _list;
  int _page = 1;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch(1);
  }

  @override
  void didUpdateWidget(_HistoryList old) {
    super.didUpdateWidget(old);
    // Compared by key, not by object: the filter object is rebuilt on every
    // notification, so `!=` would refetch on each one.
    if (old.filters.key != widget.filters.key) _fetch(1);
  }

  Future<void> _fetch(int page) async {
    final api = context.read<AuthController>().api;
    setState(() => _loading = true);
    widget.onLoadingChange(true);
    try {
      final data = await api.getApiReply(
        query: replyFilterQuery(
          page: page,
          categoryId: widget.filters.categoryId,
          subjectId: widget.filters.subjectId,
          examIds: widget.filters.examIds,
          tagIds: widget.filters.tagIds,
        ),
      );
      if (!mounted) return;
      setState(() {
        _list = data;
        _page = page;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '無法載入答題紀錄，請確認已登入。');
    } finally {
      if (mounted) setState(() => _loading = false);
      widget.onLoadingChange(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    if (_loading && list == null) return const LoadingState();
    if (_error != null) {
      return ErrorStateView(message: _error!, onRetry: () => _fetch(_page));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        Text('回顧每次練習的題目、作答與得分。', style: Theme.of(context).textTheme.bodySmall),
        if (list == null || list.data.isEmpty)
          EmptyStateView(
            message: widget.filters.hasActiveFilters
                ? '沒有符合篩選條件的答題紀錄'
                : '尚無答題紀錄',
            icon: Icons.history,
            action: widget.filters.hasActiveFilters
                ? null
                : SpiritButton(
                    label: '開始智慧練習',
                    onPressed: () => context.go(Routes.adaptive),
                  ),
          )
        else ...[
          for (final item in list.data) _HistoryCard(item: item),
          SpiritPager(
            page: _page,
            totalPages: list.paginate.totalPages,
            busy: _loading,
            onChange: _fetch,
          ),
        ],
      ],
    );
  }
}

/// One submitted batch: a standalone question, or a 題組 with its
/// sub-questions.
class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.item});

  final ReplyGroup item;

  @override
  Widget build(BuildContext context) {
    // For a group, `parentQuestion` is the 題組 header. For a standalone
    // question it is null and `children` holds one entry.
    final question =
        item.parentQuestion ??
        (item.children.isEmpty ? null : item.children.first.question);
    if (question == null) return const SizedBox.shrink();

    final isGroup = item.parentQuestion != null;
    // Only the concepts no sub-question claimed: each prints its own below,
    // and the parent carries the union of its own and all of theirs. For a
    // standalone question there are no children, so this is the whole set.
    final concepts = groupLevelConcepts(question.concept, question.children);

    return _RecordCard(
      header: _CardHeader(
        subject: item.subject.name,
        difficulty: question.adjustedDifficulty,
        chips: QuestionChips(
          typeLabel: questionTypeLabel(question.type),
          exams: [for (final exam in question.exam) exam.name],
          concepts: [for (final concept in concepts) conceptLabel(concept)],
          tags: [for (final tag in question.tag) tag.name],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: isGroup ? SpiritSpace.x6 : SpiritSpace.x3,
        children: [
          if (question.content != null) QuestionContent(question.content),
          for (final (index, child) in item.children.indexed)
            _HistoryEntry(
              child: child,
              isGroup: isGroup,
              position: index + 1,
              // One thread per post, so for a group the discussion link
              // sits once at the foot of the card instead of on each
              // sub-question.
              fbPostId: isGroup ? null : question.fbPostId,
            ),
          if (isGroup)
            Align(
              alignment: Alignment.centerRight,
              child: DiscussionLink(fbPostId: question.fbPostId),
            ),
        ],
      ),
    );
  }
}

class _HistoryEntry extends StatelessWidget {
  const _HistoryEntry({
    required this.child,
    required this.isGroup,
    required this.position,
    required this.fbPostId,
  });

  final ReplyGroupChildrenItem child;
  final bool isGroup;
  final int position;
  final String? fbPostId;

  @override
  Widget build(BuildContext context) {
    // Three states, not a boolean: MULTIPLE and CLOZE award partial credit,
    // and anything short of full marks is a question the 錯題本 tab is
    // holding -- so calling 7-of-10 答對 here contradicted that tab.
    final outcome = scoreOutcome(child.score);
    final question = child.question;

    // Only shown when the attempt fell short of full marks: printing the
    // key next to an answer that already matched it says the same thing
    // twice.
    final correctAnswer = outcome == ScoreOutcome.correct
        ? null
        : readableAnswer(question.type, question.answer, question.options) ??
              question.answer;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x2,
      children: [
        // This sub-question's own concepts, above its stem. Only for a
        // 題組: a standalone question shows them in the card header, and
        // repeating them here would print each one twice.
        if (isGroup && question.concept.isNotEmpty)
          Wrap(
            spacing: SpiritSpace.x2,
            runSpacing: SpiritSpace.x2,
            children: [
              for (final concept in question.concept)
                SpiritChip(conceptLabel(concept), tone: ChipTone.concept),
            ],
          ),
        if (isGroup && question.content != null)
          QuestionContent(question.content, fontSize: SpiritText.small),
        _StatusPanel(
          outcome: outcome,
          children: [
            if (isGroup)
              Text(
                '第 $position 題',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            _Field(label: '作答時間', value: formatTaiwanDateTime(child.createdAt)),
            _Field(
              label: '作答',
              value:
                  readableAnswer(
                    question.type,
                    child.repliedAnswer,
                    question.options,
                  ) ??
                  child.repliedAnswer ??
                  '—',
              tone: outcome,
            ),
            if (correctAnswer != null)
              _Field(
                label: '正確答案',
                value: correctAnswer,
                tone: ScoreOutcome.correct,
              ),
            _Field(label: '得分', value: formatScore(child.score), tone: outcome),
            // 問題回報 is per sub-question, where the answer key and the
            // explanation being disputed actually live -- so a 題組 gets
            // one per child rather than one for the passage.
            Row(
              spacing: SpiritSpace.x2,
              children: [
                QuestionReportButton(questionId: child.questionId),
                if (!isGroup) DiscussionLink(fbPostId: fbPostId),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 錯題本
// ---------------------------------------------------------------------------

class _WrongList extends StatefulWidget {
  const _WrongList({required this.filters, required this.onLoadingChange});

  final QueryFilters filters;
  final ValueChanged<bool> onLoadingChange;

  @override
  State<_WrongList> createState() => _WrongListState();
}

class _WrongListState extends State<_WrongList> {
  GetApiWrongQuestionResponse? _list;
  int _page = 1;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch(1);
  }

  @override
  void didUpdateWidget(_WrongList old) {
    super.didUpdateWidget(old);
    if (old.filters.key != widget.filters.key) _fetch(1);
  }

  Future<void> _fetch(int page) async {
    final api = context.read<AuthController>().api;
    setState(() => _loading = true);
    widget.onLoadingChange(true);
    try {
      final data = await api.getApiWrongQuestion(
        query: replyFilterQuery(
          page: page,
          categoryId: widget.filters.categoryId,
          subjectId: widget.filters.subjectId,
          examIds: widget.filters.examIds,
          tagIds: widget.filters.tagIds,
        ),
      );
      if (!mounted) return;
      setState(() {
        _list = data;
        _page = page;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '無法載入錯題本，請確認已登入。');
    } finally {
      if (mounted) setState(() => _loading = false);
      widget.onLoadingChange(false);
    }
  }

  /// Saves a note and patches the one entry it belongs to.
  ///
  /// The id is a `user_wrong_question` row, which sits on an entry inside a
  /// group rather than on the page item, so the patch reaches one level
  /// deeper than the row it replaces.
  Future<void> _saveNote(int id, String? note) async {
    final api = context.read<AuthController>().api;
    final updated = await api.putApiWrongQuestionByIdNote(
      id: id,
      body: wrongQuestionNoteBody(note),
    );
    final list = _list;
    if (!mounted || list == null) return;
    setState(() {
      _list = GetApiWrongQuestionResponse(
        paginate: list.paginate,
        data: [
          for (final group in list.data)
            WrongQuestionGroup(
              id: group.id,
              parentQuestion: group.parentQuestion,
              subject: group.subject,
              subjectId: group.subjectId,
              lastWrongAt: group.lastWrongAt,
              entries: [
                for (final entry in group.entries)
                  if (entry.id == id)
                    WrongQuestionEntry(
                      id: entry.id,
                      question: entry.question,
                      score: entry.score,
                      repliedAnswer: entry.repliedAnswer,
                      wrongCount: entry.wrongCount,
                      lastWrongAt: entry.lastWrongAt,
                      note: updated.note,
                      createdAt: entry.createdAt,
                      updatedAt: entry.updatedAt,
                    )
                  else
                    entry,
              ],
            ),
        ],
      );
    });
  }

  Future<void> _delete(int id) async {
    final api = context.read<AuthController>().api;
    await api.deleteApiWrongQuestionById(id: id);
    // Refetched rather than spliced out locally -- removing the last entry
    // on a page should pull in the next page's group (or show the empty
    // state), not leave a shorter page.
    //
    // Counted over entries, not groups: a page holds groups, and removing
    // one sub-question of a 題組 that still has others left must not send
    // the user back a page.
    final onPage =
        _list?.data.fold<int>(0, (n, group) => n + group.entries.length) ?? 0;
    await _fetch(onPage == 1 && _page > 1 ? _page - 1 : _page);
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    if (_loading && list == null) return const LoadingState();
    if (_error != null) {
      return ErrorStateView(message: _error!, onRetry: () => _fetch(_page));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        Text(
          '作答時未拿到滿分的題目會自動收錄在這裡，答對後也不會自動移除，'
          '你可以自己加筆記或移除。',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
        ),
        if (list == null || list.data.isEmpty)
          EmptyStateView(
            message: widget.filters.hasActiveFilters
                ? '沒有符合篩選條件的錯題'
                : '目前沒有錯題，繼續保持！',
            icon: Icons.task_alt,
          )
        else ...[
          for (final item in list.data)
            _WrongCard(item: item, onSaveNote: _saveNote, onDelete: _delete),
          SpiritPager(
            page: _page,
            totalPages: list.paginate.totalPages,
            busy: _loading,
            onChange: _fetch,
          ),
        ],
      ],
    );
  }
}

/// One top-level question and every sub-question of it the user got wrong.
///
/// A 題組 used to produce one card per wrong child, each repeating the whole
/// passage -- four wrong sub-questions of one reading comprehension meant the
/// same passage four times over. Now the passage appears once, with the wrong
/// sub-questions under it in the order they appear in the paper. A standalone
/// question arrives as a group of one and reads as it always did.
class _WrongCard extends StatefulWidget {
  const _WrongCard({
    required this.item,
    required this.onSaveNote,
    required this.onDelete,
  });

  final WrongQuestionGroup item;
  final Future<void> Function(int id, String? note) onSaveNote;
  final Future<void> Function(int id) onDelete;

  @override
  State<_WrongCard> createState() => _WrongCardState();
}

class _WrongCardState extends State<_WrongCard> {
  /// The whole card folds away, passage and sub-questions together -- the
  /// list is long enough that scrolling past a finished 題組 is the common
  /// case, and folding only the passage still left every sub-question, its
  /// note box and its two buttons in the way. Open by default, so the screen
  /// reads as it always did until something is deliberately put away. Per
  /// card and not persisted: a fold is for getting through this screen, not
  /// a setting.
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final isGroup = item.parentQuestion != null;

    // Exam and tag links only ever live on a question's top-level row, so
    // for a 題組 they sit on the parent -- a child has none of its own to
    // find. Read off the child, group cards showed no exam, concept or tag
    // at all, while the filter panel filtered on exactly those links: you
    // could filter by 學測 and get cards with no 學測 chip on them.
    final meta =
        item.parentQuestion ??
        (item.entries.isEmpty ? null : item.entries.first.question);

    // Concepts are the exception: a sub-question carries the subset it
    // tests and prints it on its own row, so the card header keeps only
    // what no sub-question claimed.
    final concepts = groupLevelConcepts(
      meta?.concept ?? const [],
      item.parentQuestion?.children ?? const [],
    );

    // Positions come from the parent's full child list, so an entry can say
    // 第 2 題／共 5 題 even when only one of the five went wrong. By
    // position rather than `sortOrder + 1`: the stored values are only
    // 0-based by convention, and anything entered by hand could start at 1
    // and silently label the first sub-question 第 2 題.
    final siblings = item.parentQuestion?.children ?? const [];
    final positionById = {
      for (final (index, child) in siblings.indexed) child.id: index + 1,
    };

    // 文意選填／篇章結構: each wrong sub-question is only a blank number, so
    // the blank gets highlighted in the passage and the sub-question says
    // which one it is instead of printing a lone 「31」. A number that
    // cannot be found in the passage is left to render as it always did.
    final blankNumbers = {
      for (final entry in item.entries)
        entry.id: blankNumberFromContent(entry.question.content),
    };
    final passage = item.parentQuestion?.content;
    final marked = passage == null
        ? const MarkedPassage('', <int>{})
        : markBlanksInPassage(passage, blankNumbers.values.whereType<int>());

    return _RecordCard(
      header: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x2,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpiritSpace.x2,
              children: [
                _SubjectName(item.subject.name),
                QuestionChips(
                  typeLabel: isGroup
                      ? '題組'
                      : questionTypeLabel(meta?.type ?? ''),
                  exams: [for (final exam in meta?.exam ?? const []) exam.name],
                  concepts: [
                    for (final concept in concepts) conceptLabel(concept),
                  ],
                  tags: [for (final tag in meta?.tag ?? const []) tag.name],
                ),
              ],
            ),
          ),
          SpiritButton(
            label: _open
                ? '收合'
                : isGroup
                ? '展開（${item.entries.length} 小題）'
                : '展開',
            icon: _open ? Icons.expand_less : Icons.expand_more,
            variant: SpiritButtonVariant.secondary,
            size: SpiritButtonSize.sm,
            onPressed: () => setState(() => _open = !_open),
          ),
        ],
      ),
      body: !_open
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x4,
              children: [
                if (isGroup && passage != null) QuestionContent(marked.html),
                for (final (index, entry) in item.entries.indexed)
                  _WrongEntry(
                    entry: entry,
                    isGroup: isGroup,
                    position: positionById[entry.question.id] ?? 0,
                    siblingCount: siblings.length,
                    blankNumber:
                        blankNumbers[entry.id] != null &&
                            marked.marked.contains(blankNumbers[entry.id])
                        ? blankNumbers[entry.id]
                        : null,
                    isFirstEntry: index == 0,
                    onSaveNote: widget.onSaveNote,
                    onDelete: widget.onDelete,
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: DiscussionLink(fbPostId: meta?.fbPostId),
                ),
              ],
            ),
    );
  }
}

/// One wrong sub-question inside a card.
///
/// Its own widget because each owns a note draft and a pending state: a
/// closure inside the card would rebuild the field and lose whatever was
/// being typed.
class _WrongEntry extends StatefulWidget {
  const _WrongEntry({
    required this.entry,
    required this.isGroup,
    required this.position,
    required this.siblingCount,
    required this.blankNumber,
    required this.isFirstEntry,
    required this.onSaveNote,
    required this.onDelete,
  });

  final WrongQuestionEntry entry;
  final bool isGroup;

  /// 1-based position among the 題組's sub-questions, 0 when unknown.
  final int position;
  final int siblingCount;

  /// The blank this sub-question stands for, when its content is only that
  /// number **and** the blank was found and highlighted in the passage
  /// above. Null means render the content normally -- including when the
  /// content is a bare number that could not be located, since the number
  /// is then all the reader has to go on.
  final int? blankNumber;

  /// First entry in its card. Only it offers the subscription prompt, so a
  /// 題組 with four wrong sub-questions shows one rather than four. Taken
  /// from the render order rather than [position], which is the
  /// sub-question's number in the paper -- getting #2 and #3 wrong but not
  /// #1 would otherwise leave no entry willing to show it.
  final bool isFirstEntry;

  final Future<void> Function(int id, String? note) onSaveNote;
  final Future<void> Function(int id) onDelete;

  @override
  State<_WrongEntry> createState() => _WrongEntryState();
}

class _WrongEntryState extends State<_WrongEntry> {
  late final TextEditingController _note;
  bool _saving = false;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _note = TextEditingController(text: widget.entry.note ?? '');
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final text = _note.text.trim();
      await widget.onSaveNote(
        widget.entry.id,
        text.isEmpty ? null : _note.text,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    setState(() => _deleting = true);
    try {
      await widget.onDelete(widget.entry.id);
    } finally {
      // No `setState` on success: the list refetches and this widget is
      // gone with it.
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final question = entry.question;

    // The same three states the 歷史紀錄 tab uses, off the same helper, so a
    // partially-credited answer carries one tone on both tabs. `score` here
    // is the most recent sub-full-mark attempt, so in practice this is
    // `partial` or `wrong` -- never `correct`.
    final outcome = scoreOutcome(entry.score);

    // What was filled in on that same attempt. Null is 「nothing recorded」
    // -- either an empty submission or a row from before the column existed
    // -- and is kept distinct from the empty string a `readableAnswer` miss
    // could produce.
    final lastWrongAnswer = entry.repliedAnswer == null
        ? null
        : readableAnswer(
                question.type,
                entry.repliedAnswer,
                question.options,
              ) ??
              entry.repliedAnswer;

    // `entitled`, not `active`: a cancelled subscription keeps its paid
    // features until the period it already paid for runs out. null is 「sync
    // has not answered」, which is not the same as 「not subscribed」 --
    // hence the three branches below rather than a boolean.
    //
    // Through `resolveEntitlement`, so beta mode opens the note editor.
    final access = resolveEntitlement(
      context.watch<AuthController>().entitlementInput,
    );
    final entitled = access == true;

    /// Whether the note control is on screen at all.
    ///
    /// The field and its save button share this so they cannot disagree --
    /// gating them separately left a lone disabled button under no field
    /// while sync was still in flight. Three states come out of it and
    /// [entitled]:
    ///
    ///  * subscriber -- the ordinary editor;
    ///  * no subscription, a note -- the same field and button, both
    ///    disabled, with a line under the box saying it is a subscriber
    ///    feature: the note reads where its author left it, and the greyed
    ///    pair is explained rather than left looking broken;
    ///  * no subscription, none -- neither; just the prompt below. An empty
    ///    disabled box sells the feature worse than a sentence does.
    final showNote =
        access != null && (entitled || (entry.note?.isNotEmpty ?? false));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x3,
      children: [
        if (widget.isGroup) const Divider(color: SpiritColors.line, height: 1),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x2,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: SpiritSpace.x1,
                children: [
                  QuestionChips(
                    typeLabel: questionTypeLabel(question.type),
                    // This sub-question's own concepts. The card header
                    // above shows only the ones no sub-question claimed.
                    concepts: [
                      for (final concept in question.concept)
                        conceptLabel(concept),
                    ],
                  ),
                  if (widget.isGroup && widget.position > 0)
                    Text(
                      '題組第 ${widget.position} 題／共 ${widget.siblingCount} 題',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                ],
              ),
            ),
            DifficultyStars(value: question.adjustedDifficulty),
          ],
        ),

        if (widget.blankNumber != null)
          Text.rich(
            TextSpan(
              style: const TextStyle(
                fontSize: SpiritText.body,
                color: SpiritColors.inkSoft,
              ),
              children: [
                const TextSpan(text: '本題為文章中標示的第 '),
                TextSpan(
                  text: '${widget.blankNumber}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: SpiritColors.ink,
                  ),
                ),
                const TextSpan(text: ' 格'),
              ],
            ),
          )
        else if (question.content != null)
          QuestionContent(question.content),

        // The attempt and the key side by side, since comparing the two is
        // what a 錯題本 entry is for. Both through `readableAnswer`, so a
        // MULTIPLE's OXOX and a CLOZE's option indices read the same way on
        // either side of the row. `lastWrongAnswer` is null for a row
        // written before `user_wrong_question.replied_answer` existed, and
        // for a question submitted blank -- the label still appears, saying
        // 未作答, because a missing row would read as 「we have no record」
        // rather than 「nothing was filled in」.
        if (question.answer != null || lastWrongAnswer != null)
          Wrap(
            spacing: SpiritSpace.x4,
            runSpacing: SpiritSpace.x1,
            children: [
              _Field(
                label: '最後答錯作答',
                value: lastWrongAnswer ?? '未作答',
                tone: outcome,
              ),
              if (question.answer != null)
                _Field(
                  label: '正確答案',
                  value:
                      readableAnswer(
                        question.type,
                        question.answer,
                        question.options,
                      ) ??
                      question.answer!,
                  tone: ScoreOutcome.correct,
                ),
            ],
          ),

        _StatusPanel(
          outcome: outcome,
          children: [
            _Field(
              label: '最後答錯時間',
              value: formatTaiwanDateTime(entry.lastWrongAt),
            ),
            _Field(label: '得分', value: formatScore(entry.score), tone: outcome),
            _Field(
              label: '答錯次數',
              value: formatNumber(entry.wrongCount),
              tone: outcome,
            ),
          ],
        ),

        // Writing a note is a subscriber feature; reading one is not.
        // Whatever was written while subscribed stays on screen -- it is the
        // user's own writing, and hiding it would read as holding it hostage
        // rather than as a locked feature. The server enforces the same
        // split (`PUT /:id/note` is behind `requireSubscription`, `GET /` is
        // not), so this is presentation, not the gate.
        if (showNote)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x2,
            children: [
              Text(
                '我的筆記',
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              TextField(
                controller: _note,
                enabled: entitled,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: '寫下這題錯在哪裡、下次要注意什麼…',
                ),
              ),
              // A greyed-out box on its own reads as a bug. This sits with
              // the box it explains -- once per locked note rather than
              // once per card, because the box is per sub-question and an
              // unexplained one further down the card is the whole
              // complaint.
              if (!entitled)
                Text(
                  '錯題筆記是訂閱功能，訂閱後可以繼續編輯這則筆記。',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
            ],
          ),

        // Once per card, not once per sub-question: four wrong
        // sub-questions of one passage would otherwise carry four copies of
        // the same prompt. `access != null` keeps it from flashing at a
        // subscriber while sync is still in flight.
        if (access != null && !entitled && widget.isFirstEntry)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x2,
            children: [
              // Skipped when the box above already said it: with no
              // subscription `showNote` only holds when this entry has a
              // note, so the remaining case is an entry with none, and the
              // sentence that sells the feature is the one to show.
              if (!showNote)
                Text(
                  '錯題筆記是訂閱功能，'
                  '訂閱後可以在每一題寫下自己錯在哪裡、下次要注意什麼。',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              SpiritButton(
                label: '查看訂閱方案',
                size: SpiritButtonSize.sm,
                onPressed: () => context.go(Routes.subscription),
              ),
            ],
          ),

        Row(
          children: [
            if (showNote)
              // Disabled rather than absent next to a disabled field: a box
              // with no button under it looks broken, where a greyed pair
              // reads as one locked control. `!entitled` is stated rather
              // than left to the draft comparison, which happens to be
              // equal too when nothing can be typed.
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _note,
                builder: (context, value, _) => SpiritButton(
                  label: '儲存筆記',
                  loadingLabel: '儲存中…',
                  loading: _saving,
                  size: SpiritButtonSize.sm,
                  onPressed:
                      !entitled || value.text == (widget.entry.note ?? '')
                      ? null
                      : _save,
                ),
              ),
            // Per sub-question, like the note above it: this is the entry's
            // own question, not the 題組 parent. Never gated -- reporting a
            // defect is doing us a favour.
            Padding(
              padding: const EdgeInsets.only(left: SpiritSpace.x2),
              child: QuestionReportButton(questionId: question.id),
            ),
            const Spacer(),
            // Not gated: removing the row is giving up data, never a paid
            // action, and it is the only way a lapsed subscriber can get rid
            // of a note they no longer want.
            SpiritButton(
              label: '從錯題本移除',
              loadingLabel: '移除中…',
              loading: _deleting,
              variant: SpiritButtonVariant.danger,
              size: SpiritButtonSize.sm,
              onPressed: _delete,
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Shared card furniture
// ---------------------------------------------------------------------------

/// `.recordCard`: a header strip over a body, both tabs the same.
class _RecordCard extends StatelessWidget {
  const _RecordCard({required this.header, required this.body});

  final Widget header;

  /// Null when the card is folded away.
  final Widget? body;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: SpiritColors.paper,
      borderRadius: BorderRadius.circular(SpiritRadius.panel),
      border: Border.all(color: SpiritColors.line),
      boxShadow: SpiritShadow.card,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(SpiritSpace.x4),
          decoration: BoxDecoration(
            color: SpiritColors.cream,
            borderRadius: BorderRadius.vertical(
              top: const Radius.circular(SpiritRadius.panel),
              bottom: Radius.circular(body == null ? SpiritRadius.panel : 0),
            ),
          ),
          child: header,
        ),
        if (body != null)
          Padding(padding: const EdgeInsets.all(SpiritSpace.x4), child: body),
      ],
    ),
  );
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.subject,
    required this.difficulty,
    required this.chips,
  });

  final String subject;
  final double difficulty;
  final Widget chips;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x2,
    children: [
      Row(
        children: [
          Expanded(child: _SubjectName(subject)),
          DifficultyStars(value: difficulty),
        ],
      ),
      chips,
    ],
  );
}

class _SubjectName extends StatelessWidget {
  const _SubjectName(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: SpiritSpace.x2,
    children: [
      const Icon(
        Icons.menu_book_outlined,
        size: SpiritSizes.iconMd,
        color: SpiritColors.leaf,
      ),
      Flexible(
        child: Text(
          name,
          style: const TextStyle(
            fontSize: SpiritText.body,
            fontWeight: FontWeight.w700,
            color: SpiritColors.forest,
          ),
        ),
      ),
    ],
  );
}

/// `.statusPanel`: the tinted block holding an attempt's facts.
///
/// The tone is keyed on the three outcomes, and it is the same mapping on
/// both tabs -- which is the whole point of the three states: a 7-of-10
/// answer must not read as 答對 on one tab while sitting in the other.
class _StatusPanel extends StatelessWidget {
  const _StatusPanel({required this.outcome, required this.children});

  final ScoreOutcome outcome;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final (background, border) = switch (outcome) {
      ScoreOutcome.correct => (
        SpiritColors.successSoft,
        SpiritColors.successBorder,
      ),
      ScoreOutcome.partial => (
        SpiritColors.warningSoft,
        SpiritColors.warningBorder,
      ),
      ScoreOutcome.wrong => (SpiritColors.dangerSoft, SpiritColors.danger),
    };
    return Container(
      padding: const EdgeInsets.all(SpiritSpace.x3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        border: Border.all(color: border.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x2,
        children: children,
      ),
    );
  }
}

/// A `label：value` pair, the value carrying the outcome's colour when it is
/// a score or an answer.
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value, this.tone});

  final String label;
  final String value;
  final ScoreOutcome? tone;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      ScoreOutcome.correct => SpiritColors.successText,
      ScoreOutcome.partial => SpiritColors.warningText,
      ScoreOutcome.wrong => SpiritColors.dangerText,
      null => SpiritColors.ink,
    };
    return Text.rich(
      TextSpan(
        style: const TextStyle(
          fontSize: SpiritText.small,
          color: SpiritColors.inkSoft,
        ),
        children: [
          TextSpan(text: '$label：'),
          TextSpan(
            text: value,
            style: TextStyle(fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}
