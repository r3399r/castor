/// The filter selection the 錯題本 and 歷史紀錄 tabs share.
///
/// Ported from `webapp/app/reply/useSharedFilters.ts`. It is one object for
/// both tabs for the reason the web gives: switching tabs must never mean
/// re-picking four filters, and both lists watch the same resolved
/// [QueryFilters] so the hidden tab is already current when it is shown.
///
/// A `ChangeNotifier` rather than a hook, so a tab can rebuild on a filter
/// change without the page rebuilding its lists' state.
library;

// `Category` hidden: Flutter's `foundation` exports a `Category`
// annotation, and this file means the API's category row.
import 'package:flutter/foundation.dart' hide Category;

import '../api/generated/api.dart';
import '../api/generated/models.dart';
import '../api/requests.dart';
import 'category_kind.dart';

/// The subset of the selection that drives list queries.
///
/// Both lists take this and refetch when it changes, whichever tab is
/// visible.
class QueryFilters {
  const QueryFilters({
    required this.categoryId,
    required this.subjectId,
    required this.examIds,
    required this.tagIds,
  });

  final int? categoryId;
  final int? subjectId;
  final List<int> examIds;
  final List<int> tagIds;

  bool get hasActiveFilters =>
      categoryId != null ||
      subjectId != null ||
      examIds.isNotEmpty ||
      tagIds.isNotEmpty;

  /// What a list compares to decide whether to refetch.
  ///
  /// A string rather than `==` on the object: the id lists are rebuilt on
  /// every change, so two equal selections are never the same object, and a
  /// reset that produces a new-but-equally-empty list must not refire the
  /// fetch. The web keys its effect on the joined strings for exactly this.
  String get key =>
      '${categoryId ?? ''}|${subjectId ?? ''}|${examIds.join(',')}|${tagIds.join(',')}';
}

class SharedFilters extends ChangeNotifier {
  SharedFilters(this._api) {
    _loadCategories();
    _loadKinds();
  }

  final CastorApi _api;

  int? _categoryId;
  int? _subjectId;
  final _examIds = <int>[];
  final _tagIds = <int>[];

  /// One chosen option per filter dimension, by dimension id.
  final _optionByDimension = <int, int>{};

  List<Category> _categories = const [];
  List<CategoryKind> _kinds = const [];
  List<GetApiCategoryByIdSubjectResponseSubjectsItem> _subjects = const [];
  List<GetApiCategoryByIdSubjectResponseFilterDimensionsItem> _dimensions =
      const [];
  List<NamedRef> _exams = const [];
  List<NamedRef> _tags = const [];

  int? get categoryId => _categoryId;
  int? get subjectId => _subjectId;
  List<int> get examIds => List.unmodifiable(_examIds);
  List<int> get tagIds => List.unmodifiable(_tagIds);
  Map<int, int> get optionByDimension => Map.unmodifiable(_optionByDimension);
  List<GetApiCategoryByIdSubjectResponseFilterDimensionsItem> get dimensions =>
      _dimensions;
  List<NamedRef> get exams => _exams;
  List<NamedRef> get tags => _tags;

  bool get hasActiveFilters => queryFilters.hasActiveFilters;

  QueryFilters get queryFilters => QueryFilters(
    categoryId: _categoryId,
    subjectId: _subjectId,
    examIds: examIds,
    tagIds: tagIds,
  );

  /// Only families that have categories.
  ///
  /// The panel exists to offer choices, and a family with none offers
  /// nothing -- unlike the practice screen, which keeps its empty groups
  /// because each is a card that has to hold its place in a grid, while
  /// these are stacked rows where an empty one is just a heading over
  /// nothing.
  List<CategoryGroup<Category>> get categoryGroups => groupCategoriesByKind(
    _kinds,
    _categories,
    (c) => c.kind,
  ).where((group) => group.categories.isNotEmpty).toList();

  Future<void> _loadCategories() async {
    try {
      final res = await _api.getApiCategory(query: {'limit': allItemsLimit});
      _categories = res.data;
      notifyListeners();
    } catch (error) {
      debugPrint('Failed to load the categories: $error');
    }
  }

  /// The exam families, for the headings the categories sit under.
  ///
  /// Codes, labels and order all come from the server -- this file must not
  /// hold a copy, the same rule the practice screen follows. A failure
  /// leaves the list empty and [groupCategoriesByKind] then falls back to
  /// one group per kind found in the data, so every category still renders;
  /// the heading is the raw code until the catalogue arrives.
  Future<void> _loadKinds() async {
    try {
      final res = await _api.getApiCategoryKind();
      _kinds = res.data;
      notifyListeners();
    } catch (error) {
      debugPrint('Failed to load the category kinds: $error');
    }
  }

  /// Picking a category, or unpicking the one already chosen.
  ///
  /// Every dependent selection is cleared in this call rather than in a
  /// reaction to the id changing: one notification, and by the time a list
  /// sees the new category the subject, exams and tags are already
  /// consistent with it. Doing it in two steps let a list fire once with a
  /// new category and the previous category's exam ids.
  Future<void> selectCategory(int id) async {
    final next = _categoryId == id ? null : id;
    _categoryId = next;
    _subjectId = null;
    _optionByDimension.clear();
    _examIds.clear();
    _tagIds.clear();
    _exams = const [];
    _tags = const [];
    if (next == null) {
      _subjects = const [];
      _dimensions = const [];
      notifyListeners();
      return;
    }
    notifyListeners();
    try {
      final res = await _api.getApiCategoryByIdSubject(id: next);
      // Still the category the user is looking at? They can tap another
      // before this answers.
      if (_categoryId != next) return;
      _subjects = res.subjects;
      _dimensions = res.filterDimensions;
      _pruneSelections();
      notifyListeners();
    } catch (error) {
      debugPrint('Failed to load the subjects of category $next: $error');
    }
  }

  Future<void> selectSubject(int id) async {
    final next = _subjectId == id ? null : id;
    _subjectId = next;
    _examIds.clear();
    _tagIds.clear();
    if (next == null) {
      _exams = const [];
      _tags = const [];
      notifyListeners();
      return;
    }
    notifyListeners();
    try {
      final detail = await _api.getApiSubjectById(id: next);
      if (_subjectId != next) return;
      _exams = detail.exams;
      _tags = detail.tags;
      notifyListeners();
    } catch (error) {
      debugPrint('Failed to load subject $next: $error');
    }
  }

  void toggleFilterOption(int dimensionId, int optionId) {
    if (_optionByDimension[dimensionId] == optionId) {
      _optionByDimension.remove(dimensionId);
    } else {
      _optionByDimension[dimensionId] = optionId;
    }
    _pruneSelections();
    notifyListeners();
  }

  void toggleExam(int id) {
    _examIds.contains(id) ? _examIds.remove(id) : _examIds.add(id);
    notifyListeners();
  }

  void toggleTag(int id) {
    _tagIds.contains(id) ? _tagIds.remove(id) : _tagIds.add(id);
    notifyListeners();
  }

  void clear() {
    _categoryId = null;
    _subjectId = null;
    _optionByDimension.clear();
    _examIds.clear();
    _tagIds.clear();
    _subjects = const [];
    _dimensions = const [];
    _exams = const [];
    _tags = const [];
    notifyListeners();
  }

  /// The dimensions in the server's order.
  List<GetApiCategoryByIdSubjectResponseFilterDimensionsItem>
  get _sortedDimensions =>
      [..._dimensions]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  /// Which options of each dimension can be shown, as a cascade.
  ///
  /// A dimension's options are filtered to those whose parent is still
  /// reachable: with 學科 chosen, 學科 narrows what 範圍 may offer.
  Map<
    int,
    List<GetApiCategoryByIdSubjectResponseFilterDimensionsItemOptionsItem>
  >
  get visibleOptionsByDimension {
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
  List<GetApiCategoryByIdSubjectResponseSubjectsItem> get filteredSubjects {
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

  /// Drops selections the cascade has just invalidated.
  ///
  /// Two of them, and both are cases the user cannot see coming:
  ///
  ///  * a dimension pick can narrow the subject list out from under the
  ///    chosen subject, which has to clear the subject *and* its exams and
  ///    tags together, or the next fetch filters by a paper that belongs to
  ///    a subject no longer selected;
  ///  * a pick in an earlier dimension can hide the option chosen in a
  ///    later one, which would otherwise keep filtering invisibly.
  ///
  /// Called inside the handler that changed something rather than from a
  /// listener, so the whole adjustment is one notification.
  void _pruneSelections() {
    final visible = visibleOptionsByDimension;
    _optionByDimension.removeWhere((dimensionId, optionId) {
      final options = visible[dimensionId];
      return options != null && !options.any((option) => option.id == optionId);
    });

    final subjectId = _subjectId;
    if (subjectId == null) return;
    if (filteredSubjects.any((subject) => subject.id == subjectId)) return;
    _subjectId = null;
    _examIds.clear();
    _tagIds.clear();
    _exams = const [];
    _tags = const [];
  }
}
