/// 智慧練習 -- `webapp/app/adaptive/AdaptiveClient.tsx`.
///
/// The screen the product is for: pick a category, a subject and as many
/// filters as you like, draw a set of questions weighted to what you have
/// got wrong, answer them, send them all in one request.
///
/// Three rules carried over from the web, each of which has a failure
/// behind it:
///
///  * **One request per batch.** `POST /api/reply` takes the whole set, and
///    every reply in one call shares a `repliedAt` -- which is what groups
///    them into a single 作答記錄 row. Sending one call per question would
///    file ten history rows and break the screen the history is read on.
///  * **Nothing here decides who may practise.** Drawing and replying are
///    gated by the server (403 `BETA_ACCESS_REQUIRED`); this screen opens an
///    invitation dialog, and the two catch blocks fall back on the same
///    dialog so that an invite revoked mid-session stops the next request.
///  * **The draw is not reproducible.** Asking again for 「the same ten」
///    answers with a different ten, so an in-progress set is persisted --
///    see [PracticeDraft], which also says why it outlives the process here
///    and not on the web.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_error.dart';
import '../api/generated/models.dart';
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../core/answer_display.dart';
import '../core/beta.dart';
import '../core/category_kind.dart';
import '../core/number_format.dart';
import '../core/practice_draft.dart';
import '../core/question_blank.dart';
import '../core/question_concept.dart';
import '../core/score_outcome.dart';
import '../core/site_contact.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/question_content.dart';
import '../widgets/question_meta.dart';
import '../widgets/ui.dart';

/// What the question grid and the strip both paint for one page.
typedef _Progress = ({
  bool answered,
  bool graded,
  ScoreOutcome? result,
  String label,
});

/// How many questions one draw may ask for.
///
/// The web's own four. Worth noting for the layout: ten is the ceiling, so
/// the strip of question numbers always fits a phone's width -- which is
/// why there is no 「open the question list」 sheet here, the control the
/// web needs because its strip is sized for a desktop row.
const _targets = [1, 2, 5, 10];

class AdaptivePage extends StatefulWidget {
  const AdaptivePage({super.key});

  @override
  State<AdaptivePage> createState() => _AdaptivePageState();
}

class _AdaptivePageState extends State<AdaptivePage> {
  static const _store = PracticeDraftStore();

  // ----- the catalogue ----------------------------------------------------

  List<Category> _categories = const [];
  List<CategoryKind> _kinds = const [];
  List<GetApiCategoryByIdSubjectResponseSubjectsItem> _subjects = const [];
  List<GetApiCategoryByIdSubjectResponseFilterDimensionsItem> _dimensions =
      const [];
  List<NamedRef> _exams = const [];
  List<GetApiSubjectByIdResponseConceptGroupsItem> _conceptGroups = const [];
  List<NamedRef> _tags = const [];

  // ----- the selection ----------------------------------------------------

  int? _categoryId;

  /// The exam family whose panel is open. '' until the catalogue arrives;
  /// what the tabs highlight is [resolveActiveKind] of this, never this.
  String _kindCode = '';

  int? _subjectId;
  final _examIds = <int>[];
  final _conceptIds = <int>[];
  final _tagIds = <int>[];
  final _optionByDimension = <int, int>{};
  int _target = 5;

  /// -1 means 「not counted yet」, which is not 「no questions」: the start
  /// button is disabled by `<= 0`, so the two must stay distinguishable.
  int _questionCount = -1;

  /// Which count request is current, so a slower answer for filters the user
  /// has moved off cannot overwrite a newer one.
  int _countRequest = 0;

  // ----- the practice -----------------------------------------------------

  List<QuestionDetail> _questions = const [];

  /// `_offsets[i]` is where page `i`'s replies start in [_replies].
  List<int> _offsets = const [];

  final _replied = <int, String>{};
  List<PostApiReplyResponse>? _replies;
  int _index = 0;

  /// Dwell time per page, in milliseconds. Plain fields rather than state:
  /// they are read when leaving a page and on submit, and nothing on screen
  /// shows them, so accumulating into them must not rebuild anything.
  final _pageTime = <int, int>{};
  DateTime _pageEnteredAt = DateTime.now();

  bool _loading = false;
  bool _submitting = false;
  bool _draftReady = false;

  @override
  void initState() {
    super.initState();
    _restore();
    _loadCategories();
    _loadKinds();
  }

  // -------------------------------------------------------------------------
  // The draft
  // -------------------------------------------------------------------------

  Future<void> _restore() async {
    final draft = await _store.read();
    if (!mounted) {
      return;
    }
    setState(() {
      if (draft != null) {
        _categoryId = draft.categoryId;
        _kindCode = draft.kindCode;
        _subjectId = draft.subjectId;
        _examIds
          ..clear()
          ..addAll(draft.examIds);
        _conceptIds
          ..clear()
          ..addAll(draft.conceptIds);
        _tagIds
          ..clear()
          ..addAll(draft.tagIds);
        _optionByDimension
          ..clear()
          ..addAll(draft.optionByDimension);
        _target = draft.target;
        _questions = draft.questions;
        _offsets = draft.responseOffsets;
        _replied
          ..clear()
          ..addAll(draft.repliedAnswer);
        _replies = draft.replies;
        _index = draft.currentIndex;
        _pageTime
          ..clear()
          ..addAll(draft.pageTimeMs);
        _pageEnteredAt = DateTime.now();
      }
      _draftReady = true;
    });
    // The settings behind a restored set, so 重新篩選 lands on the filters
    // the questions were drawn with rather than on an empty screen.
    final categoryId = _categoryId;
    if (categoryId != null) await _loadSubjects(categoryId, reset: false);
    final subjectId = _subjectId;
    if (subjectId != null) await _loadSubjectDetail(subjectId, reset: false);
  }

  /// Saves, or clears when there is nothing to save.
  ///
  /// Called from every handler that changes something worth keeping rather
  /// than from one place watching all of it: `setState` has no equivalent of
  /// the web's dependency array, and a save on every rebuild would write the
  /// whole question set to disk on each keystroke-equivalent tap.
  void _saveDraft() {
    if (!_draftReady) return;
    if (_questions.isEmpty) {
      _store.clear();
      return;
    }
    _store.write(
      PracticeDraft(
        categoryId: _categoryId,
        kindCode: _kindCode,
        subjectId: _subjectId,
        examIds: List.of(_examIds),
        conceptIds: List.of(_conceptIds),
        tagIds: List.of(_tagIds),
        optionByDimension: Map.of(_optionByDimension),
        target: _target,
        questions: _questions,
        responseOffsets: _offsets,
        repliedAnswer: Map.of(_replied),
        replies: _replies,
        currentIndex: _index,
        pageTimeMs: Map.of(_pageTime),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // The catalogue
  // -------------------------------------------------------------------------

  Future<void> _loadCategories() async {
    try {
      final res = await context.read<AuthController>().api.getApiCategory(
        query: {'limit': allItemsLimit},
      );
      if (mounted) setState(() => _categories = res.data);
    } catch (error) {
      debugPrint('Failed to load the categories: $error');
    }
  }

  /// The exam families, and the order to lay them out in.
  ///
  /// A failure leaves the list empty and [groupCategoriesByKind] then falls
  /// back to one group per kind found in the data, so the screen still lists
  /// every category rather than going blank.
  Future<void> _loadKinds() async {
    try {
      final res = await context.read<AuthController>().api.getApiCategoryKind();
      if (mounted) setState(() => _kinds = res.data);
    } catch (error) {
      debugPrint('Failed to load the category kinds: $error');
    }
  }

  Future<void> _loadSubjects(int categoryId, {required bool reset}) async {
    if (reset) {
      setState(() {
        _subjectId = null;
        _optionByDimension.clear();
        _examIds.clear();
        _conceptIds.clear();
        _tagIds.clear();
        _exams = const [];
        _conceptGroups = const [];
        _tags = const [];
        _questionCount = -1;
      });
    }
    try {
      final res = await context
          .read<AuthController>()
          .api
          .getApiCategoryByIdSubject(id: categoryId);
      if (!mounted || _categoryId != categoryId) return;
      setState(() {
        _subjects = res.subjects;
        _dimensions = res.filterDimensions;
      });
    } catch (error) {
      debugPrint('Failed to load the subjects of category $categoryId: $error');
    }
  }

  Future<void> _loadSubjectDetail(int subjectId, {required bool reset}) async {
    try {
      final detail = await context.read<AuthController>().api.getApiSubjectById(
        id: subjectId,
      );
      if (!mounted || _subjectId != subjectId) return;
      setState(() {
        _exams = detail.exams;
        _conceptGroups = detail.conceptGroups;
        _tags = detail.tags;
      });
    } catch (error) {
      debugPrint('Failed to load subject $subjectId: $error');
    }
  }

  /// How many questions the current filters match.
  ///
  /// Built from [practiceFilterQuery], the same helper the draw uses, so the
  /// figure the start button is enabled by and the set it then asks for
  /// cannot be filtered differently.
  ///
  /// The web needs a `subjectJustChanged` guard here because its effect
  /// fires once with the new subject and the previous subject's filters and
  /// again after a second effect has cleared them. There is nothing to guard
  /// against in this version: picking a subject clears the filters and then
  /// counts, in one handler.
  Future<void> _refreshCount() async {
    final subjectId = _subjectId;
    if (subjectId == null) return;
    final token = ++_countRequest;
    setState(() => _questionCount = -1);
    try {
      final res = await context.read<AuthController>().api.getApiQuestionCount(
        query: practiceFilterQuery(
          subjectId: subjectId,
          examIds: _examIds,
          conceptIds: _conceptIds,
          tagIds: _tagIds,
        ),
      );
      if (!mounted || token != _countRequest) return;
      setState(() => _questionCount = res.total);
    } catch (error) {
      debugPrint('Failed to count the matching questions: $error');
    }
  }

  // -------------------------------------------------------------------------
  // Selection
  // -------------------------------------------------------------------------

  List<CategoryGroup<Category>> get _categoryGroups =>
      groupCategoriesByKind(_kinds, _categories, (category) => category.kind);

  bool get _filtersLocked => _questions.isNotEmpty;

  void _changeKind(String code) {
    // Switching families hides whatever was selected, so the downstream
    // selection goes with it -- unless the selected category belongs to the
    // family being switched to, which is what a restored draft does.
    final selectedKind = _categories
        .where((category) => category.id == _categoryId)
        .map((category) => category.kind)
        .firstWhere((kind) => true, orElse: () => '');
    setState(() => _kindCode = code);
    if (_categoryId != null && selectedKind == code) return;
    setState(() {
      _categoryId = null;
      _subjectId = null;
      _optionByDimension.clear();
      _examIds.clear();
      _conceptIds.clear();
      _tagIds.clear();
      _subjects = const [];
      _dimensions = const [];
      _exams = const [];
      _conceptGroups = const [];
      _tags = const [];
      _questionCount = -1;
    });
  }

  void _selectCategory(int id) {
    setState(() => _categoryId = id);
    _loadSubjects(id, reset: true);
  }

  void _selectSubject(int id) {
    setState(() {
      _subjectId = id;
      _examIds.clear();
      _conceptIds.clear();
      _tagIds.clear();
      _exams = const [];
      _conceptGroups = const [];
      _tags = const [];
    });
    _loadSubjectDetail(id, reset: true);
    _refreshCount();
  }

  void _toggleDimensionOption(int dimensionId, int optionId) {
    setState(() {
      if (_optionByDimension[dimensionId] == optionId) {
        _optionByDimension.remove(dimensionId);
      } else {
        _optionByDimension[dimensionId] = optionId;
      }
      _prune();
    });
  }

  void _toggleId(List<int> ids, int id) {
    setState(() => ids.contains(id) ? ids.remove(id) : ids.add(id));
    _refreshCount();
  }

  void _clearAdvanced() {
    setState(() {
      _examIds.clear();
      _conceptIds.clear();
      _tagIds.clear();
    });
    _refreshCount();
  }

  /// Drops selections the cascade has just invalidated.
  ///
  /// Called inside the handler that changed something rather than from a
  /// listener, so the whole adjustment is one rebuild. Two cases, both
  /// invisible to the user:
  ///
  ///  * a pick in an earlier dimension can hide the option chosen in a later
  ///    one, which would otherwise keep filtering with nothing on screen to
  ///    say so;
  ///  * a dimension pick can narrow the subject list out from under the
  ///    chosen subject, which has to take its exams, concepts and tags with
  ///    it.
  void _prune() {
    final visible = _visibleOptions;
    _optionByDimension.removeWhere((dimensionId, optionId) {
      final options = visible[dimensionId];
      return options != null && !options.any((option) => option.id == optionId);
    });

    final subjectId = _subjectId;
    if (subjectId == null) return;
    if (_filteredSubjects.any((subject) => subject.id == subjectId)) return;
    _subjectId = null;
    _examIds.clear();
    _conceptIds.clear();
    _tagIds.clear();
    _exams = const [];
    _conceptGroups = const [];
    _tags = const [];
    _questionCount = -1;
  }

  List<GetApiCategoryByIdSubjectResponseFilterDimensionsItem>
  get _sortedDimensions =>
      [..._dimensions]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  /// Which options of each dimension can be shown, as a cascade: with 學科
  /// chosen, 學科 narrows what 範圍 may offer.
  Map<
    int,
    List<GetApiCategoryByIdSubjectResponseFilterDimensionsItemOptionsItem>
  >
  get _visibleOptions {
    final visible =
        <
          int,
          List<GetApiCategoryByIdSubjectResponseFilterDimensionsItemOptionsItem>
        >{};
    var validParents = <int?>{null};
    for (final dimension in _sortedDimensions) {
      final options = dimension.options
          .where((option) => validParents.contains(option.parentId))
          .toList();
      visible[dimension.id] = options;
      final chosen = _optionByDimension[dimension.id];
      validParents = chosen != null
          ? <int?>{chosen}
          : options.map((option) => option.id as int?).toSet();
    }
    return visible;
  }

  /// The subjects the chosen options leave, intersected across dimensions.
  List<GetApiCategoryByIdSubjectResponseSubjectsItem> get _filteredSubjects {
    var allowed = _subjects.map((subject) => subject.id).toSet();
    for (final dimension in _sortedDimensions) {
      final chosen = _optionByDimension[dimension.id];
      if (chosen == null) continue;
      for (final option in dimension.options) {
        if (option.id != chosen) continue;
        allowed = option.subjectIds.where(allowed.contains).toSet();
      }
    }
    return _subjects.where((subject) => allowed.contains(subject.id)).toList();
  }

  /// Whether the concept pills need their group's name above them.
  ///
  /// Only when some group holds more than one concept: a list of groups that
  /// each hold exactly one would print every heading twice over, once as the
  /// heading and once as the pill.
  bool get _showConceptGroupHeaders =>
      _conceptGroups.any((group) => group.concepts.length > 1);

  // -------------------------------------------------------------------------
  // Drawing and submitting
  // -------------------------------------------------------------------------

  /// Whether this user may practise at all.
  ///
  /// Three states: true to carry on, false to answer 開始作答 with the invite
  /// dialog, null while `POST /user/sync` is still in flight -- which is not
  /// 「not invited」, so nothing may treat it as a refusal.
  ///
  /// **Nothing on this screen is hidden or disabled on a false.** Everything
  /// up to 開始作答 is free to use and worth seeing, and a screen that
  /// refuses before being asked for anything reads as broken rather than as
  /// invite-only. Presentation only: the gate is the server's 403.
  bool? get _practiceAccess =>
      resolvePracticeAccess(context.read<AuthController>().practiceInput);

  Future<void> _draw() async {
    final subjectId = _subjectId;
    if (subjectId == null) return;
    // Drawing questions is the gated action, so this is where the dialog
    // belongs. Returning before the request is what makes this the normal
    // path rather than an error path: a user off the list never sees a
    // failed fetch, just the invitation.
    if (_practiceAccess == false) {
      await _showBetaGate();
      return;
    }
    setState(() {
      _questions = const [];
      _replies = null;
      _offsets = const [];
      _replied.clear();
      _index = 0;
      _pageTime.clear();
      _pageEnteredAt = DateTime.now();
      _loading = true;
    });
    final api = context.read<AuthController>().api;
    try {
      final results = await api.getApiQuestionAdaptive(
        query: practiceFilterQuery(
          subjectId: subjectId,
          examIds: _examIds,
          conceptIds: _conceptIds,
          tagIds: _tagIds,
          count: _target,
        ),
      );
      if (!mounted) return;
      setState(() => _questions = results);
      _saveDraft();
    } catch (error) {
      // The authoritative refusal, as opposed to `_practiceAccess` above:
      // reached when an invite was revoked mid-session, or when this build
      // has BETA_MODE off while the API has it on.
      if (error is ApiError && error.code == 'BETA_ACCESS_REQUIRED') {
        await _showBetaGate();
      } else {
        debugPrint('Failed to draw a practice set: $error');
        if (mounted) _snack('目前無法取得題目，請稍後再試。');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    if (!_canSubmit || _submitting) return;
    setState(() => _submitting = true);
    _flushPageTime();
    final api = context.read<AuthController>().api;
    try {
      final entries = <ReplyEntry>[];
      final offsets = <int>[];
      for (final (pageIndex, question) in _questions.indexed) {
        offsets.add(entries.length);
        final pageMs = _pageTime[pageIndex] ?? 0;
        if (question.type == 'GROUP') {
          // The page's time split evenly across the sub-questions: the user
          // moved between them without the screen changing, so there is no
          // per-child measurement to send and an unsplit page time would
          // report each child as having taken the whole page.
          final childMs = question.children.isEmpty
              ? pageMs
              : (pageMs / question.children.length).round();
          for (final child in question.children) {
            entries.add(
              ReplyEntry(
                questionId: child.id,
                repliedAnswer: _replied[child.id] ?? '',
                durationMs: childMs,
              ),
            );
          }
        } else {
          entries.add(
            ReplyEntry(
              questionId: question.id,
              repliedAnswer: _replied[question.id] ?? '',
              durationMs: pageMs,
            ),
          );
        }
      }
      final res = await api.postApiReply(body: replyBody(entries));
      if (!mounted) return;
      setState(() {
        _replies = res;
        _offsets = offsets;
      });
      _saveDraft();
      await _showResult();
    } catch (error) {
      if (error is ApiError && error.code == 'BETA_ACCESS_REQUIRED') {
        await _showBetaGate();
      } else {
        debugPrint('Failed to submit the practice set: $error');
        if (mounted) _snack('送出失敗，作答內容仍保留，請稍後再試一次。');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _reset() {
    _store.clear();
    setState(() {
      _questions = const [];
      _replies = null;
      _offsets = const [];
      _replied.clear();
      _index = 0;
      _pageTime.clear();
      _pageEnteredAt = DateTime.now();
      _optionByDimension.clear();
      _examIds.clear();
      _conceptIds.clear();
      _tagIds.clear();
    });
    _refreshCount();
  }

  void _snack(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  // -------------------------------------------------------------------------
  // Paging
  // -------------------------------------------------------------------------

  void _flushPageTime() {
    final now = DateTime.now();
    _pageTime[_index] =
        (_pageTime[_index] ?? 0) +
        now.difference(_pageEnteredAt).inMilliseconds;
    _pageEnteredAt = now;
  }

  void _goTo(int index) {
    if (index < 0 || index >= _questions.length || index == _index) return;
    _flushPageTime();
    setState(() => _index = index);
    _saveDraft();
  }

  void _answer(int questionId, String value) {
    setState(() => _replied[questionId] = value);
    _saveDraft();
  }

  List<_Progress> get _progress => [
    for (final (index, question) in _questions.indexed)
      () {
        final offset = index < _offsets.length ? _offsets[index] : 0;
        final replies = _replies;
        final answered = question.type == 'GROUP'
            ? question.children.every((child) => _replied.containsKey(child.id))
            : _replied.containsKey(question.id);
        final scores = <double>[];
        var graded = replies != null;
        final count = question.type == 'GROUP' ? question.children.length : 1;
        for (var i = 0; i < count; i++) {
          final reply = replies != null && offset + i < replies.length
              ? replies[offset + i]
              : null;
          if (reply == null) {
            graded = false;
          } else {
            scores.add(reply.score);
          }
        }
        final result = graded ? combinedOutcome(scores) : null;
        return (
          answered: answered,
          graded: graded,
          result: result,
          label: switch (result) {
            ScoreOutcome.correct => '答對',
            ScoreOutcome.partial => '部分答對',
            ScoreOutcome.wrong => '答錯',
            null => answered ? '已作答' : '未作答',
          },
        );
      }(),
  ];

  bool get _canSubmit =>
      _questions.isNotEmpty &&
      _questions.every(
        (question) => question.type == 'GROUP'
            ? question.children.every((child) => _replied.containsKey(child.id))
            : _replied.containsKey(question.id),
      );

  int get _firstUnanswered => _questions.indexWhere(
    (question) => question.type == 'GROUP'
        ? !question.children.every((child) => _replied.containsKey(child.id))
        : !_replied.containsKey(question.id),
  );

  bool get _isLastQuestion => _index == _questions.length - 1;

  String get _primaryLabel => _replies != null
      ? '下一題'
      : _canSubmit
      ? '確認送出'
      : _isLastQuestion
      ? '前往未答題'
      : '下一題';

  void _primaryAction() {
    if (_loading || _submitting) return;
    if (_replies != null) {
      _goTo(_index + 1);
      return;
    }
    if (_canSubmit) {
      _submit();
      return;
    }
    if (!_isLastQuestion) {
      _goTo(_index + 1);
      return;
    }
    if (_firstUnanswered >= 0) _goTo(_firstUnanswered);
  }

  // -------------------------------------------------------------------------
  // Dialogs
  // -------------------------------------------------------------------------

  /// The only place the closed beta is explained, since nothing else on this
  /// screen changes for a user off the list. Dismissible: they close it and
  /// go on using everything that is not gated.
  Future<void> _showBetaGate() => showSpiritDialog<void>(
    context: context,
    title: '封閉測試中',
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        Text(
          '智慧練習目前還在封閉測試，抽題與作答只開放給封測名單中的帳號。'
          '你的帳號還不在名單上，其他功能都可以照常使用。',
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(height: SpiritText.leadingRelaxed),
        ),
        // The announcement post is the primary action, not the contact
        // form: what beta opens and how to ask to join is maintained
        // there, so it can change without a release (this dialog's text
        // cannot -- a store build is slower than a webapp deploy, which is
        // why the copy says as little as it can). Threads is named beside
        // it because it is the same person at the other end, for anyone who
        // does not use Facebook, and the form stays as an inline link
        // rather than disappearing -- it is still the channel the terms,
        // privacy and contact screens point at.
        const _BetaInviteRoutes(),
      ],
    ),
    actions: (dialogContext) => [
      SpiritButton(
        label: '看封測公告',
        trailingIcon: Icons.open_in_new,
        onPressed: () {
          Navigator.of(dialogContext).pop();
          launchUrl(
            Uri.parse(kBetaAnnouncementUrl),
            mode: LaunchMode.externalApplication,
          );
        },
      ),
      SpiritButton(
        label: '知道了',
        variant: SpiritButtonVariant.secondary,
        onPressed: () => Navigator.of(dialogContext).pop(),
      ),
    ],
  );

  Future<void> _confirmLeave() async {
    final leave = await showSpiritDialog<bool>(
      context: context,
      title: '離開練習？',
      builder: (context) => Column(
        spacing: SpiritSpace.x4,
        children: [
          const Icon(
            Icons.error_outline,
            size: 40,
            color: SpiritColors.inkSoft,
          ),
          Text(
            _replies != null ? '確定要離開作答模式嗎？' : '確定要離開作答模式嗎？目前尚未送出的作答內容將不會儲存。',
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(height: SpiritText.leadingRelaxed),
          ),
        ],
      ),
      actions: (dialogContext) => [
        SpiritButton(
          label: '繼續作答',
          variant: SpiritButtonVariant.secondary,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        SpiritButton(
          label: '確認離開',
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    );
    if (leave == true && mounted) _reset();
  }

  Future<void> _showResult() {
    final replies = _replies ?? const <PostApiReplyResponse>[];
    final totalScore = replies.fold<double>(
      0,
      (sum, reply) => sum + reply.score,
    );
    final points = replies.fold<int>(
      0,
      (sum, reply) => sum + reply.awardedPoints,
    );
    // 正確 counts full marks only, so the tally agrees with what lands in
    // 錯題本 (anything under full). A partial answer gets its own figure
    // instead of being folded into either side.
    var correct = 0;
    var partial = 0;
    var wrong = 0;
    for (final reply in replies) {
      switch (scoreOutcome(reply.score)) {
        case ScoreOutcome.correct:
          correct++;
        case ScoreOutcome.partial:
          partial++;
        case ScoreOutcome.wrong:
          wrong++;
      }
    }

    HapticFeedback.lightImpact();
    return showSpiritDialog<void>(
      context: context,
      title: '練習結果',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x4,
        children: [
          Column(
            children: [
              Text('此次練習一共獲得', style: Theme.of(context).textTheme.bodyMedium),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatScore(totalScore),
                    style: const TextStyle(
                      fontSize: SpiritText.displayMd,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                      color: SpiritColors.forest,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: SpiritSpace.x2),
                    child: Text(
                      ' 分',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: SpiritSpace.x1,
                children: [
                  const Icon(
                    Icons.monetization_on_outlined,
                    size: SpiritSizes.iconSm,
                    color: SpiritColors.goldInk,
                  ),
                  Text(
                    '+${formatNumber(points)} 積分',
                    style: const TextStyle(
                      fontSize: SpiritText.small,
                      fontWeight: FontWeight.w700,
                      color: SpiritColors.goldInk,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Row(
            spacing: SpiritSpace.x3,
            children: [
              Expanded(
                child: _ScoreTile(
                  count: correct,
                  label: '正確',
                  background: SpiritColors.successSoft,
                  foreground: SpiritColors.successText,
                ),
              ),
              // Only when there is one, so a set with no partial-credit
              // question keeps the two-tile layout it always had.
              if (partial > 0)
                Expanded(
                  child: _ScoreTile(
                    count: partial,
                    label: '部分',
                    background: SpiritColors.warningSoft,
                    foreground: SpiritColors.goldInk,
                  ),
                ),
              Expanded(
                child: _ScoreTile(
                  count: wrong,
                  label: '錯誤',
                  background: SpiritColors.dangerSoft,
                  foreground: SpiritColors.dangerText,
                ),
              ),
            ],
          ),
        ],
      ),
      actions: (dialogContext) => [
        SpiritButton(
          label: '好',
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final practising = _questions.isNotEmpty;
    return AppShell(
      // The header and footer go while a set is open, as they do on the web:
      // the question wants the height, and both lead away from an
      // unsubmitted set.
      header: !practising,
      footer: !practising,
      scrollable: !practising,
      child: AuthGuard(
        child: practising ? _practice(context) : PageBody(child: _settings()),
      ),
    );
  }

  // ----- the settings screen ----------------------------------------------

  Widget _settings() {
    if (!_draftReady || _loading) {
      return const LoadingState(label: '選題中…');
    }

    final groups = _categoryGroups;
    final activeKind = resolveActiveKind(_kinds, _kindCode);
    final visible = _visibleOptions;
    final subjects = _filteredSubjects;
    final hasAdvanced =
        _exams.isNotEmpty || _conceptGroups.isNotEmpty || _tags.isNotEmpty;
    final advancedSelected =
        _examIds.isNotEmpty || _conceptIds.isNotEmpty || _tagIds.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x6,
      children: [
        const PageHeading(title: '智慧練習', subtitle: '制定今天的學習計畫，我們幫你挑出最適合的練習題目。'),

        // 考試類別. One tab per family, the categories of the open one
        // below it -- the web's mobile layout, which is the one a phone
        // gets. Its desktop grid of a card per family has no counterpart
        // here; three cards stacked would be three headings and one list
        // each, which is what the tabs already are.
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: SpiritSpace.x3,
          children: [
            const SectionHeading(title: '考試類別', icon: Icons.flag_outlined),
            if (groups.isNotEmpty)
              SpiritTabs<String>(
                label: '考試類別',
                value: activeKind,
                onChanged: _filtersLocked ? (_) {} : _changeKind,
                items: [
                  for (final group in groups)
                    (
                      value: group.kind.code,
                      label: group.kind.name,
                      icon: null,
                    ),
                ],
              ),
            SpiritCard(
              child: Builder(
                builder: (context) {
                  final open = groups
                      .where((group) => group.kind.code == activeKind)
                      .toList();
                  if (open.isEmpty) {
                    return const LoadingState();
                  }
                  final categories = open.first.categories;
                  // 尚未開放 rather than an empty grid: that is what the
                  // web's two hard-coded lists used to say implicitly, with
                  // five disabled buttons nobody could ever press.
                  if (categories.isEmpty) {
                    return Text(
                      '尚未開放',
                      style: Theme.of(context).textTheme.bodySmall,
                    );
                  }
                  return Wrap(
                    spacing: SpiritSpace.x2,
                    runSpacing: SpiritSpace.x2,
                    children: [
                      for (final category in categories)
                        _OptionPill(
                          label: category.name,
                          tone: _PillTone.category,
                          selected: _categoryId == category.id,
                          onTap: _filtersLocked
                              ? null
                              : () => _selectCategory(category.id),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),

        // 篩選條件: one choice per dimension, cascading.
        if (_categoryId != null && _dimensions.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x3,
            children: [
              const SectionHeading(
                title: '篩選條件',
                icon: Icons.psychology_outlined,
              ),
              SpiritCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: SpiritSpace.x4,
                  children: [
                    for (final dimension in _sortedDimensions)
                      _OptionRow(
                        label: dimension.name,
                        children: [
                          for (final option
                              in visible[dimension.id] ?? dimension.options)
                            _OptionPill(
                              label: option.name,
                              tone: _PillTone.category,
                              selected:
                                  _optionByDimension[dimension.id] == option.id,
                              onTap: _filtersLocked
                                  ? null
                                  : () => _toggleDimensionOption(
                                      dimension.id,
                                      option.id,
                                    ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),

        // 選擇科目.
        if (_categoryId != null && subjects.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x3,
            children: [
              const SectionHeading(title: '選擇科目', icon: Icons.menu_book),
              SpiritCard(
                child: Wrap(
                  spacing: SpiritSpace.x2,
                  runSpacing: SpiritSpace.x2,
                  children: [
                    for (final subject in subjects)
                      _OptionPill(
                        label: subject.name,
                        tone: _PillTone.subject,
                        selected: _subjectId == subject.id,
                        onTap: _filtersLocked
                            ? null
                            : () => _selectSubject(subject.id),
                      ),
                  ],
                ),
              ),
            ],
          ),

        // 進階篩選: papers, concepts and tags, all multi-select.
        if (_subjectId != null && hasAdvanced)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x3,
            children: [
              SectionHeading(
                title: '進階篩選',
                icon: Icons.filter_alt_outlined,
                trailing: advancedSelected && !_filtersLocked
                    ? SpiritButton(
                        label: '清空',
                        icon: Icons.close,
                        variant: SpiritButtonVariant.quiet,
                        size: SpiritButtonSize.sm,
                        onPressed: _clearAdvanced,
                      )
                    : null,
              ),
              SpiritCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: SpiritSpace.x4,
                  children: [
                    if (_exams.isNotEmpty)
                      _OptionRow(
                        label: '選擇試卷',
                        hint: '（可複選）',
                        children: [
                          for (final exam in _exams)
                            _OptionPill(
                              label: exam.name,
                              tone: _PillTone.exam,
                              selected: _examIds.contains(exam.id),
                              onTap: _filtersLocked
                                  ? null
                                  : () => _toggleId(_examIds, exam.id),
                            ),
                        ],
                      ),
                    // The heading alone, with each group's own pills under
                    // it: 選擇觀念 is the level, and a group's name is one
                    // step in from it.
                    if (_conceptGroups.isNotEmpty && _showConceptGroupHeaders)
                      const _OptionRow(
                        label: '選擇觀念',
                        hint: '（可複選）',
                        children: [],
                      ),
                    if (_conceptGroups.isNotEmpty && _showConceptGroupHeaders)
                      for (final group in _conceptGroups)
                        _OptionRow(
                          label: group.name,
                          dense: true,
                          children: [
                            for (final concept in group.concepts)
                              _OptionPill(
                                label: concept.name,
                                tone: _PillTone.concept,
                                selected: _conceptIds.contains(concept.id),
                                onTap: _filtersLocked
                                    ? null
                                    : () => _toggleId(_conceptIds, concept.id),
                              ),
                          ],
                        ),
                    if (_conceptGroups.isNotEmpty && !_showConceptGroupHeaders)
                      _OptionRow(
                        label: '選擇觀念',
                        hint: '（可複選）',
                        children: [
                          for (final group in _conceptGroups)
                            for (final concept in group.concepts)
                              _OptionPill(
                                label: concept.name,
                                tone: _PillTone.concept,
                                selected: _conceptIds.contains(concept.id),
                                onTap: _filtersLocked
                                    ? null
                                    : () => _toggleId(_conceptIds, concept.id),
                              ),
                        ],
                      ),
                    if (_tags.isNotEmpty)
                      _OptionRow(
                        label: '選擇標籤',
                        hint: '（可複選）',
                        children: [
                          for (final tag in _tags)
                            _OptionPill(
                              label: tag.name,
                              tone: _PillTone.tag,
                              selected: _tagIds.contains(tag.id),
                              onTap: _filtersLocked
                                  ? null
                                  : () => _toggleId(_tagIds, tag.id),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),

        // 練習題數 and the start button.
        SpiritPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x4,
            children: [
              const SectionHeading(
                title: '練習題數',
                icon: Icons.edit_note_outlined,
              ),
              Row(
                spacing: SpiritSpace.x2,
                children: [
                  for (final count in _targets)
                    Expanded(
                      child: _Segment(
                        label: '$count',
                        selected: _target == count,
                        onTap: _filtersLocked
                            ? null
                            : () {
                                setState(() => _target = count);
                                _saveDraft();
                              },
                      ),
                    ),
                ],
              ),
              if (_questionCount >= 0)
                Text(
                  '共有 ${formatNumber(_questionCount)} 題符合條件',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              SpiritButton(
                label: '開始作答',
                trailingIcon: Icons.arrow_forward,
                loading: _loading,
                loadingLabel: '選題中…',
                onPressed:
                    _subjectId == null ||
                        _filtersLocked ||
                        _questionCount <= 0 ||
                        // `== null`, deliberately not `!= true`: a user off
                        // the closed-beta list must still be able to press
                        // this, because the press is what opens the invite
                        // dialog. Only 「not known yet」 blocks.
                        _practiceAccess == null
                    ? null
                    : _draw,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ----- the practice screen ----------------------------------------------

  Widget _practice(BuildContext context) {
    final question = _questions[_index.clamp(0, _questions.length - 1)];
    final offset = _index < _offsets.length ? _offsets[_index] : 0;
    final replies = _replies;
    final progress = _progress;
    final answered = progress.where((item) => item.answered).length;
    final busy = _loading || _submitting;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The action row. Fixed above the question rather than below it: a
        // phone's keyboard never opens on this screen (every answer is a
        // tap), and the question is what should move under a thumb reaching
        // for 下一題.
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: SpiritSpace.x4,
            vertical: SpiritSpace.x3,
          ),
          decoration: const BoxDecoration(
            color: SpiritColors.paper,
            border: Border(bottom: BorderSide(color: SpiritColors.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x3,
            children: [
              Row(
                spacing: SpiritSpace.x3,
                children: [
                  if (replies != null)
                    SpiritButton(
                      label: '重新篩選',
                      variant: SpiritButtonVariant.secondary,
                      size: SpiritButtonSize.sm,
                      onPressed: busy ? null : _reset,
                    )
                  else
                    SpiritButton(
                      label: '離開',
                      icon: Icons.close,
                      variant: SpiritButtonVariant.secondary,
                      size: SpiritButtonSize.sm,
                      onPressed: busy ? null : _confirmLeave,
                    ),
                  Expanded(
                    child: replies != null
                        ? SpiritButton(
                            label: '再練一組',
                            variant: SpiritButtonVariant.quiet,
                            size: SpiritButtonSize.sm,
                            loading: _loading,
                            loadingLabel: '選題中…',
                            onPressed: busy ? null : _draw,
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: SpiritSpace.x1,
                            children: [
                              Text(
                                '完成度 $answered/${_questions.length}',
                                textAlign: TextAlign.right,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                              SpiritProgress(
                                value: answered,
                                max: _questions.length,
                                label: '完成度 $answered/${_questions.length}',
                              ),
                            ],
                          ),
                  ),
                ],
              ),
              // The question numbers. Ten at most, so they fit without the
              // scroll the web's strip needs -- but scrollable anyway, for a
              // very narrow phone at a large text size.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: SpiritSpace.x2,
                  children: [
                    for (final (index, item) in progress.indexed)
                      _QuestionNumber(
                        index: index,
                        progress: item,
                        current: index == _index,
                        onTap: busy ? null : () => _goTo(index),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),

        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(SpiritSpace.x4),
            child: _QuestionCard(
              question: question,
              index: _index,
              total: _questions.length,
              replies: replies,
              offset: offset,
              answerOf: (id) => _replied[id] ?? '',
              onAnswer: _answer,
            ),
          ),
        ),

        // The primary action, in the one place a thumb reaches.
        Container(
          padding: const EdgeInsets.fromLTRB(
            SpiritSpace.x4,
            SpiritSpace.x3,
            SpiritSpace.x4,
            SpiritSpace.x3,
          ),
          decoration: const BoxDecoration(
            color: SpiritColors.paper,
            border: Border(top: BorderSide(color: SpiritColors.line)),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              spacing: SpiritSpace.x3,
              children: [
                SpiritButton(
                  label: '上一題',
                  icon: Icons.chevron_left,
                  variant: SpiritButtonVariant.secondary,
                  onPressed: _index == 0 || busy
                      ? null
                      : () => _goTo(_index - 1),
                ),
                Expanded(
                  child: SpiritButton(
                    label: _primaryLabel,
                    trailingIcon: _replies == null && _canSubmit
                        ? Icons.check
                        : Icons.chevron_right,
                    loading: _submitting,
                    loadingLabel: '送出中…',
                    expand: true,
                    onPressed: busy || (replies != null && _isLastQuestion)
                        ? null
                        : _primaryAction,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// The question card
// ---------------------------------------------------------------------------

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.question,
    required this.index,
    required this.total,
    required this.replies,
    required this.offset,
    required this.answerOf,
    required this.onAnswer,
  });

  final QuestionDetail question;
  final int index;
  final int total;
  final List<PostApiReplyResponse>? replies;
  final int offset;
  final String Function(int questionId) answerOf;
  final void Function(int questionId, String value) onAnswer;

  PostApiReplyResponse? _replyAt(int position) {
    final list = replies;
    if (list == null || position >= list.length) return null;
    return list[position];
  }

  @override
  Widget build(BuildContext context) {
    // The card header prints what a 題組 tests as a whole; each sub-question
    // prints its own below. Without the subtraction every per-child concept
    // would appear twice, because the parent row carries the union of its
    // own and all of its children's.
    final headerConcepts = groupLevelConcepts(
      question.concept,
      question.children,
    );
    final submitted = replies != null;
    final own = _replyAt(offset);

    return SpiritPanel(
      padding: const EdgeInsets.all(SpiritSpace.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x4,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      'Q${index + 1}',
                      style: const TextStyle(
                        fontSize: SpiritText.heading,
                        fontWeight: FontWeight.w800,
                        color: SpiritColors.forest,
                      ),
                    ),
                    Text(
                      ' / $total',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              DifficultyStars(value: question.adjustedDifficulty),
            ],
          ),
          QuestionChips(
            typeLabel: questionTypeLabel(question.type),
            exams: [for (final exam in question.exam) exam.name],
            concepts: [
              for (final concept in headerConcepts) conceptLabel(concept),
            ],
            tags: [for (final tag in question.tag) tag.name],
          ),
          if (question.content != null) QuestionContent(question.content),
          if (question.answer != null)
            _AnswerInput(
              questionId: question.id,
              type: question.type,
              options: question.options,
              answerKey: question.answer,
              content: question.content,
              value: answerOf(question.id),
              onAnswer: (value) => onAnswer(question.id, value),
              disabled: submitted,
              correctAnswer: own?.correctAnswer,
            ),
          if (question.type != 'GROUP' && own != null)
            _ResultBox(
              reply: own,
              type: question.type,
              options: question.options,
            ),

          // A 題組's sub-questions, each with its own type chip, concepts,
          // input and result.
          if (question.type == 'GROUP')
            for (final (childIndex, child) in question.children.indexed)
              _ChildBlock(
                child: child,
                value: answerOf(child.id),
                onAnswer: (value) => onAnswer(child.id, value),
                disabled: submitted,
                reply: _replyAt(offset + childIndex),
              ),
        ],
      ),
    );
  }
}

class _ChildBlock extends StatelessWidget {
  const _ChildBlock({
    required this.child,
    required this.value,
    required this.onAnswer,
    required this.disabled,
    required this.reply,
  });

  final QuestionDetailChild child;
  final String value;
  final ValueChanged<String> onAnswer;
  final bool disabled;
  final PostApiReplyResponse? reply;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(top: SpiritSpace.x4),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: SpiritColors.line)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x3,
      children: [
        // The card header can only show the parent's type, which is 題組 --
        // it says nothing about the sub-question in front of you. The
        // concepts sit here for the same reason; empty for a 題組 authored
        // before 2026-11-22, whose concepts are all on the parent and so
        // all in the header.
        QuestionChips(
          typeLabel: questionTypeLabel(child.type),
          concepts: [
            for (final concept in child.concept) conceptLabel(concept),
          ],
        ),
        if (child.content != null)
          QuestionContent(child.content, fontSize: SpiritText.body),
        if (child.answer != null)
          _AnswerInput(
            questionId: child.id,
            type: child.type,
            options: child.options,
            answerKey: child.answer,
            content: child.content,
            value: value,
            onAnswer: onAnswer,
            disabled: disabled,
            correctAnswer: reply?.correctAnswer,
          ),
        if (reply != null)
          _ResultBox(reply: reply!, type: child.type, options: child.options),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Answering
// ---------------------------------------------------------------------------

/// The options for one question, whatever its type.
///
/// Takes the five fields it needs rather than a whole question, because it
/// renders a 題組's sub-questions as well as standalone ones -- those carry
/// no uuid, subject, links or children of their own.
///
/// `value` means something different per type: an option label for SINGLE
/// and TRUE_FALSE, an O/X mask for MULTIPLE, one character per blank for
/// FILL and CLOZE. Each branch works out 「picked」 and 「right」 for itself
/// and the styling stays in one place -- the web had a version of this that
/// compared the whole answer string to an option label for every type, which
/// can only ever be true for SINGLE, so MULTIPLE and FILL looked
/// unanswerable.
class _AnswerInput extends StatelessWidget {
  const _AnswerInput({
    required this.questionId,
    required this.type,
    required this.options,
    required this.answerKey,
    required this.content,
    required this.value,
    required this.onAnswer,
    required this.disabled,
    required this.correctAnswer,
  });

  final int questionId;
  final String type;
  final String? options;

  /// The stored answer. Its **length** is what says how many blanks a FILL
  /// or CLOZE has.
  final String? answerKey;

  final String? content;
  final String value;
  final ValueChanged<String> onAnswer;
  final bool disabled;
  final String? correctAnswer;

  bool get _submitted => correctAnswer != null;

  List<String> get _options =>
      options == null || options!.isEmpty ? const [] : options!.split('|');

  @override
  Widget build(BuildContext context) {
    switch (type) {
      case 'TRUE_FALSE':
        return _grid([
          for (final option in const ['True', 'False'])
            _option(
              label: option == 'True' ? '是' : '非',
              selected: value == option,
              correct: correctAnswer == option,
              onTap: () => onAnswer(option),
            ),
        ]);

      case 'SINGLE':
        return _grid([
          for (final option in _options)
            _option(
              label: option,
              selected: value == option,
              correct: correctAnswer == option,
              onTap: () => onAnswer(option),
            ),
        ]);

      case 'MULTIPLE':
        // One character per option: O picked, X not. The same shape as the
        // answer the server stores, so the mask is edited in place and sent
        // as is.
        final mask = value.isEmpty ? 'X' * _options.length : value;
        return _grid([
          for (final (index, option) in _options.indexed)
            _option(
              label: option,
              selected: index < mask.length && mask[index] == 'O',
              correct:
                  correctAnswer != null &&
                  index < correctAnswer!.length &&
                  correctAnswer![index] == 'O',
              onTap: () {
                final picked = index < mask.length && mask[index] == 'O';
                onAnswer(
                  mask.substring(0, index) +
                      (picked ? 'X' : 'O') +
                      mask.substring(index + 1),
                );
              },
            ),
        ]);

      case 'FILL':
      case 'CLOZE':
        final blanks = answerKey?.length ?? 0;
        // '@' is on neither option set, so an untouched blank matches
        // nothing.
        final filled = value.isEmpty ? '@' * blanks : value;
        // FILL's blanks are the digits of one number, written ①②③ in the
        // question, so rows 1..n line up with it already. A CLOZE keeps the
        // paper's numbers, and the rows are labelled from the passage so
        // that the row and the article agree -- those numbers need not start
        // at 1 or be contiguous.
        //
        // All or nothing: a label list of a different length than the answer
        // would attach label i to the wrong row, so it is dropped entirely
        // in favour of 1..n rather than used in part.
        final passageLabels = type == 'CLOZE'
            ? blankNumbersFromPassage(content)
            : const <int>[];
        final rowLabels = passageLabels.length == blanks
            ? passageLabels
            : const <int>[];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var blank = 0; blank < blanks; blank++)
              Container(
                padding: EdgeInsets.only(
                  top: blank == 0 ? 0 : SpiritSpace.x3,
                  bottom: blank == blanks - 1 ? 0 : SpiritSpace.x3,
                ),
                decoration: BoxDecoration(
                  // A rule between rows rather than just a gap: a CLOZE has
                  // up to ten of these stacked up, each a full row of option
                  // buttons, and with only whitespace between them it is
                  // hard to see where one blank's choices end and the next
                  // blank's begin.
                  border: blank == 0
                      ? null
                      : const Border(top: BorderSide(color: SpiritColors.line)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: SpiritSpace.x2,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: SpiritSpace.x2),
                      child: Text(
                        '${blank < rowLabels.length ? rowLabels[blank] : blank + 1}.',
                        style: const TextStyle(
                          fontSize: SpiritText.small,
                          fontWeight: FontWeight.w700,
                          color: SpiritColors.inkSoft,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _grid([
                        for (final option in _options)
                          _option(
                            label: option,
                            selected:
                                blank < filled.length &&
                                filled[blank] == option,
                            correct:
                                correctAnswer != null &&
                                blank < correctAnswer!.length &&
                                correctAnswer![blank] == option,
                            onTap: () => onAnswer(
                              filled.substring(0, blank) +
                                  option +
                                  filled.substring(blank + 1),
                            ),
                          ),
                      ]),
                    ),
                  ],
                ),
              ),
          ],
        );
    }
    // GROUP, or a type this build does not know: the children carry the
    // inputs, and the column is a varchar, so a reader cannot assume the six.
    return const SizedBox.shrink();
  }

  Widget _grid(List<Widget> children) => Wrap(
    spacing: SpiritSpace.x2,
    runSpacing: SpiritSpace.x2,
    children: children,
  );

  Widget _option({
    required String label,
    required bool selected,
    required bool correct,
    required VoidCallback onTap,
  }) => _OptionButton(
    label: label,
    selected: selected,
    correct: correct,
    submitted: _submitted,
    // Disabled while a reply is on screen as well as while the whole screen
    // is busy: the answer is final once marked, and a tap that silently
    // changed nothing would read as a broken button.
    onTap: disabled || _submitted ? null : onTap,
  );
}

class _OptionButton extends StatelessWidget {
  const _OptionButton({
    required this.label,
    required this.selected,
    required this.correct,
    required this.submitted,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool correct;
  final bool submitted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (background, foreground, border) = switch ((
      submitted,
      correct,
      selected,
    )) {
      // Marked: the right answer is always shown, a wrong pick is shown as
      // wrong, and everything else goes quiet.
      (true, true, _) => (
        SpiritColors.successSoft,
        SpiritColors.successText,
        SpiritColors.success,
      ),
      (true, false, true) => (
        SpiritColors.dangerSoft,
        SpiritColors.dangerText,
        SpiritColors.danger,
      ),
      (true, false, false) => (
        SpiritColors.mist,
        SpiritColors.muted,
        SpiritColors.line,
      ),
      (false, _, true) => (
        SpiritColors.forest,
        SpiritColors.onDark,
        SpiritColors.forest,
      ),
      (false, _, false) => (
        SpiritColors.paper,
        SpiritColors.ink,
        SpiritColors.line,
      ),
    };

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(SpiritRadius.control),
          child: Container(
            constraints: const BoxConstraints(minWidth: 56, minHeight: 44),
            padding: const EdgeInsets.symmetric(
              horizontal: SpiritSpace.x4,
              vertical: SpiritSpace.x2,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(SpiritRadius.control),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: SpiritSpace.x1,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: SpiritText.body,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
                if (submitted && correct)
                  const Icon(
                    Icons.check,
                    size: SpiritSizes.iconSm,
                    color: SpiritColors.successText,
                  ),
                if (submitted && selected && !correct)
                  const Icon(
                    Icons.close,
                    size: SpiritSizes.iconSm,
                    color: SpiritColors.dangerText,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The marked result for one question: the verdict, the answer key and the
/// score.
class _ResultBox extends StatelessWidget {
  const _ResultBox({
    required this.reply,
    required this.type,
    required this.options,
  });

  final PostApiReplyResponse reply;
  final String type;
  final String? options;

  @override
  Widget build(BuildContext context) {
    // Not a boolean: a partially-credited answer (MULTIPLE, CLOZE) is
    // neither right nor wrong. See `core/score_outcome.dart` for why the cut
    // is at full marks.
    final outcome = scoreOutcome(reply.score);
    final (background, foreground, border) = switch (outcome) {
      ScoreOutcome.correct => (
        SpiritColors.successSoft,
        SpiritColors.successText,
        SpiritColors.successBorder,
      ),
      ScoreOutcome.partial => (
        SpiritColors.warningSoft,
        SpiritColors.goldInk,
        SpiritColors.warningBorder,
      ),
      ScoreOutcome.wrong => (
        SpiritColors.dangerSoft,
        SpiritColors.dangerText,
        SpiritColors.danger,
      ),
    };
    // Through `readableAnswer`, so an O/X mask and a blank string are read
    // back as the options they stand for rather than printed raw.
    final answerText =
        readableAnswer(type, reply.correctAnswer, options) ??
        reply.correctAnswer;

    return Container(
      padding: const EdgeInsets.all(SpiritSpace.x3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x2,
        children: [
          Row(
            spacing: SpiritSpace.x2,
            children: [
              Icon(
                switch (outcome) {
                  ScoreOutcome.correct => Icons.check_circle,
                  ScoreOutcome.partial => Icons.remove_circle,
                  ScoreOutcome.wrong => Icons.cancel,
                },
                size: SpiritSizes.iconMd,
                color: foreground,
              ),
              Text(
                switch (outcome) {
                  ScoreOutcome.correct => '答對了！',
                  ScoreOutcome.partial => '部分答對',
                  ScoreOutcome.wrong => '答錯了',
                },
                style: TextStyle(
                  fontSize: SpiritText.body,
                  fontWeight: FontWeight.w700,
                  color: foreground,
                ),
              ),
            ],
          ),
          Text.rich(
            TextSpan(
              style: Theme.of(context).textTheme.bodySmall,
              children: [
                const TextSpan(text: '正確答案：'),
                TextSpan(
                  text: answerText,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: SpiritColors.ink,
                  ),
                ),
                const TextSpan(text: '　得分：'),
                TextSpan(
                  text: formatScore(reply.score),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: SpiritColors.ink,
                  ),
                ),
              ],
            ),
          ),
          DiscussionLink(fbPostId: reply.fbPostId),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Small pieces
// ---------------------------------------------------------------------------

/// The four filter levels each carry their own tint, as the web's option
/// classes do.
enum _PillTone { category, subject, exam, concept, tag }

class _OptionPill extends StatelessWidget {
  const _OptionPill({
    required this.label,
    required this.tone,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final _PillTone tone;
  final bool selected;

  /// Null disables it -- while a set is open, which is what locks the
  /// filters to what the questions were drawn with.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (tone) {
      _PillTone.category => (SpiritColors.mist, SpiritColors.forest),
      _PillTone.subject => (SpiritColors.badgeType, SpiritColors.badgeTypeText),
      _PillTone.exam => (SpiritColors.badgeExam, SpiritColors.badgeExamText),
      _PillTone.concept => (
        SpiritColors.badgeConcept,
        SpiritColors.badgeConceptText,
      ),
      _PillTone.tag => (SpiritColors.badgeTag, SpiritColors.badgeTagText),
    };

    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: selected ? SpiritColors.forest : background,
        borderRadius: BorderRadius.circular(SpiritRadius.pill),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(SpiritRadius.pill),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(
              horizontal: SpiritSpace.x4,
              vertical: SpiritSpace.x2,
            ),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: SpiritText.small,
                  fontWeight: FontWeight.w600,
                  color: selected ? SpiritColors.onDark : foreground,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One labelled row of pills, with the web's 「（可複選）」 hint.
class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.children,
    this.hint,
    this.dense = false,
  });

  final String label;
  final List<Widget> children;
  final String? hint;

  /// A concept group's own heading, one level in from 選擇觀念.
  final bool dense;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: dense ? SpiritSpace.x3 : 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x2,
      children: [
        Text.rich(
          TextSpan(
            style: Theme.of(context).textTheme.labelSmall,
            children: [
              TextSpan(
                text: label,
                style: TextStyle(
                  fontWeight: dense ? FontWeight.w600 : FontWeight.w700,
                  color: dense ? SpiritColors.muted : SpiritColors.inkSoft,
                ),
              ),
              if (hint != null)
                TextSpan(
                  text: ' $hint',
                  style: const TextStyle(color: SpiritColors.mutedSoft),
                ),
            ],
          ),
        ),
        if (children.isNotEmpty)
          Wrap(
            spacing: SpiritSpace.x2,
            runSpacing: SpiritSpace.x2,
            children: children,
          ),
      ],
    ),
  );
}

/// One of the 練習題數 segments.
class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onTap == null ? 0.5 : 1,
    child: Material(
      color: selected ? SpiritColors.forest : SpiritColors.cream,
      borderRadius: BorderRadius.circular(SpiritRadius.control),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(SpiritRadius.control),
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(SpiritRadius.control),
            border: Border.all(
              color: selected ? SpiritColors.forest : SpiritColors.line,
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: SpiritText.body,
                fontWeight: FontWeight.w700,
                color: selected ? SpiritColors.onDark : SpiritColors.ink,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// One number in the strip above the question.
class _QuestionNumber extends StatelessWidget {
  const _QuestionNumber({
    required this.index,
    required this.progress,
    required this.current,
    required this.onTap,
  });

  final int index;
  final _Progress progress;
  final bool current;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = progress.graded
        ? switch (progress.result) {
            ScoreOutcome.wrong => (
              SpiritColors.dangerSoft,
              SpiritColors.dangerText,
            ),
            ScoreOutcome.partial => (
              SpiritColors.warningSoft,
              SpiritColors.goldInk,
            ),
            _ => (SpiritColors.successSoft, SpiritColors.successText),
          }
        : progress.answered
        ? (SpiritColors.mist, SpiritColors.forest)
        : (SpiritColors.paper, SpiritColors.muted);

    return Semantics(
      button: true,
      selected: current,
      label: '第 ${index + 1} 題，${progress.label}${current ? '，目前題目' : ''}',
      child: Material(
        color: background,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: current ? SpiritColors.gold : SpiritColors.line,
                width: current ? 2 : 1,
              ),
            ),
            child: Center(
              child: ExcludeSemantics(
                child: progress.graded
                    ? Icon(
                        switch (progress.result) {
                          ScoreOutcome.wrong => Icons.close,
                          ScoreOutcome.partial => Icons.remove,
                          _ => Icons.check,
                        },
                        size: SpiritSizes.iconSm,
                        color: foreground,
                      )
                    : Text(
                        '${index + 1}',
                        style: TextStyle(
                          fontSize: SpiritText.small,
                          fontWeight: FontWeight.w700,
                          color: foreground,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScoreTile extends StatelessWidget {
  const _ScoreTile({
    required this.count,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final int count;
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: SpiritSpace.x4,
      vertical: SpiritSpace.x3,
    ),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(SpiritRadius.control),
    ),
    child: Column(
      children: [
        Text(
          '$count',
          style: TextStyle(
            fontSize: SpiritText.section,
            fontWeight: FontWeight.w800,
            color: foreground,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: SpiritText.small,
            fontWeight: FontWeight.w600,
            color: foreground,
          ),
        ),
      ],
    ),
  );
}

/// The second paragraph of the 封閉測試中 dialog: where to ask for an invite.
///
/// Its own widget because the two inline links need [TapGestureRecognizer]s,
/// and a recognizer has to be disposed with the widget that made it -- one
/// built inline in a `builder` leaks a gesture arena entry on every rebuild,
/// which the framework asserts about in debug and quietly accumulates in
/// release. The same reason `legal_doc.dart` keeps its runs in a State.
///
/// Links rather than two more buttons: the Facebook post is the one action
/// worth a button, and a dialog with four of them reads as four equal
/// choices when only one is the route we want people to take.
class _BetaInviteRoutes extends StatefulWidget {
  const _BetaInviteRoutes();

  @override
  State<_BetaInviteRoutes> createState() => _BetaInviteRoutesState();
}

class _BetaInviteRoutesState extends State<_BetaInviteRoutes> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  TextSpan _link(String text, String url) {
    final recognizer = TapGestureRecognizer()
      ..onTap = () =>
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    _recognizers.add(recognizer);
    return TextSpan(
      text: text,
      style: const TextStyle(
        color: SpiritColors.teal,
        fontWeight: FontWeight.w600,
        decoration: TextDecoration.underline,
        decorationColor: SpiritColors.teal,
      ),
      recognizer: recognizer,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilt from scratch each time, so the list is cleared with it rather
    // than growing across rebuilds.
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();

    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(
            text:
                '封測的開放範圍與報名方式都寫在粉絲專頁的公告裡，看完照著上面的方式'
                '私訊粉絲專頁就可以報名。不方便用 Facebook 的話，也可以在 Threads 私訊 ',
          ),
          _link('@$kThreadsHandle', kThreadsUrl),
          const TextSpan(text: '，或改用 '),
          _link('聯絡表單', kSupportFormUrl),
          const TextSpan(text: '（$kSupportReplyWindow內回覆）。'),
        ],
      ),
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
    );
  }
}
