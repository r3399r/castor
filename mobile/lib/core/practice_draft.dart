/// The in-progress practice set, kept across launches.
///
/// The port of the `castor:adaptive-practice-draft` object `AdaptiveClient`
/// writes to `sessionStorage`, and the reason it exists is the same: a drawn
/// set of questions is not reproducible. `GET /api/question/adaptive` picks
/// from the subject by weight, so re-asking for 「the same ten」 answers with
/// a different ten, and anything the user had already typed would be gone.
///
/// **It outlives the process here, where the web's does not.** A browser tab
/// keeps its `sessionStorage` for as long as the tab is open, and the web
/// deliberately chose that over `localStorage` so a closed tab is a finished
/// session. A phone has no equivalent of 「the tab is still open」: the OS
/// backgrounds and then kills an app to reclaim memory, with no warning and
/// no user intent behind it, and a user who answered nine of ten questions,
/// took a call and came back to an empty screen would have lost real work to
/// a decision nobody made. So this is `shared_preferences`, and
/// [PracticeDraftStore.clear] is called on every path the web clears its own
/// on -- 離開, 重新篩選, and a fresh draw.
///
/// **What is in it.** The questions as the API returned them, which includes
/// their `answer` keys. That is not a new exposure: the API serves the key
/// with the question to every client, which is how a reply can be marked
/// without a round trip, and this file sits in the app's own sandbox. It is
/// worth knowing before anything else is added here.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/generated/models.dart';

/// Everything needed to put the practice screen back as it was.
class PracticeDraft {
  const PracticeDraft({
    required this.categoryId,
    required this.kindCode,
    required this.subjectId,
    required this.examIds,
    required this.conceptIds,
    required this.tagIds,
    required this.optionByDimension,
    required this.target,
    required this.questions,
    required this.responseOffsets,
    required this.repliedAnswer,
    required this.replies,
    required this.currentIndex,
    required this.pageTimeMs,
  });

  final int? categoryId;

  /// The exam family's `code`, stored as the plain string it is.
  ///
  /// Not validated on the way in or out: `resolveActiveKind` checks it
  /// against the catalogue at render time, and validating here would mean
  /// the draft could not be restored until `GET /api/category/kind` had
  /// answered.
  final String kindCode;

  final int? subjectId;
  final List<int> examIds;
  final List<int> conceptIds;
  final List<int> tagIds;
  final Map<int, int> optionByDimension;
  final int target;

  /// The drawn set. A draft with none of these is not a draft.
  final List<QuestionDetail> questions;

  /// `responseOffsets[i]` is where question `i`'s answers start in
  /// [replies] -- a 題組 occupies one page and as many replies as it has
  /// children.
  final List<int> responseOffsets;

  /// What the user typed, by question id (a 題組's children each have their
  /// own entry).
  final Map<int, String> repliedAnswer;

  /// The graded result, or null while the set is unsubmitted.
  final List<PostApiReplyResponse>? replies;

  final int currentIndex;

  /// Dwell time per page, in milliseconds, by page index.
  final Map<int, int> pageTimeMs;

  Map<String, Object?> toJson() => {
    'categoryId': categoryId,
    'kindCode': kindCode,
    'subjectId': subjectId,
    'examIds': examIds,
    'conceptIds': conceptIds,
    'tagIds': tagIds,
    // JSON object keys are strings whatever the map's key type is, so the
    // two int-keyed maps are written as entry pairs rather than quietly
    // becoming `{"3": 7}` and needing a parse on the way back.
    'optionByDimension': optionByDimension.entries
        .map((entry) => [entry.key, entry.value])
        .toList(),
    'target': target,
    'questions': questions.map((question) => question.toJson()).toList(),
    'responseOffsets': responseOffsets,
    'repliedAnswer': repliedAnswer.entries
        .map((entry) => [entry.key, entry.value])
        .toList(),
    'replies': replies?.map((reply) => reply.toJson()).toList(),
    'currentIndex': currentIndex,
    'pageTimeMs': pageTimeMs.entries
        .map((entry) => [entry.key, entry.value])
        .toList(),
  };

  /// Reads a draft back, or null when there is nothing usable in it.
  ///
  /// Every field is checked, exactly as the web's restore does: this is a
  /// file on a device, it can be from an older build of the app, and a cast
  /// that throws here would make the practice screen unopenable until the
  /// app's data was cleared.
  static PracticeDraft? fromJson(Map<String, Object?> json) {
    final rawQuestions = json['questions'];
    if (rawQuestions is! List || rawQuestions.isEmpty) return null;
    final questions = <QuestionDetail>[];
    for (final entry in rawQuestions) {
      if (entry is! Map) return null;
      questions.add(QuestionDetail.fromJson(Map<String, dynamic>.from(entry)));
    }

    final rawReplies = json['replies'];
    final replies = rawReplies is List
        ? [
            for (final entry in rawReplies)
              if (entry is Map)
                PostApiReplyResponse.fromJson(Map<String, dynamic>.from(entry)),
          ]
        : null;

    final index = json['currentIndex'];
    return PracticeDraft(
      categoryId: json['categoryId'] is int ? json['categoryId'] as int : null,
      kindCode: json['kindCode'] is String ? json['kindCode'] as String : '',
      subjectId: json['subjectId'] is int ? json['subjectId'] as int : null,
      examIds: _intList(json['examIds']),
      conceptIds: _intList(json['conceptIds']),
      tagIds: _intList(json['tagIds']),
      optionByDimension: _intPairs(json['optionByDimension']),
      target: json['target'] is int ? json['target'] as int : 5,
      questions: questions,
      responseOffsets: _intList(json['responseOffsets']),
      repliedAnswer: _stringPairs(json['repliedAnswer']),
      replies: replies,
      currentIndex: index is int ? index.clamp(0, questions.length - 1) : 0,
      pageTimeMs: _intPairs(json['pageTimeMs']),
    );
  }

  static List<int> _intList(Object? value) =>
      value is List ? value.whereType<int>().toList() : const [];

  static Map<int, int> _intPairs(Object? value) {
    if (value is! List) return {};
    final out = <int, int>{};
    for (final entry in value) {
      if (entry is List && entry.length == 2) {
        final key = entry[0];
        final item = entry[1];
        if (key is int && item is int) out[key] = item;
      }
    }
    return out;
  }

  static Map<int, String> _stringPairs(Object? value) {
    if (value is! List) return {};
    final out = <int, String>{};
    for (final entry in value) {
      if (entry is List && entry.length == 2) {
        final key = entry[0];
        final item = entry[1];
        if (key is int && item is String) out[key] = item;
      }
    }
    return out;
  }
}

/// Where the draft lives on the device.
class PracticeDraftStore {
  const PracticeDraftStore();

  /// The web's own key, deliberately: there is one draft and this is what it
  /// is called in both halves of the product, so a bug report that names it
  /// means the same thing either side.
  static const _key = 'castor:adaptive-practice-draft';

  Future<PracticeDraft?> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        await clear();
        return null;
      }
      final draft = PracticeDraft.fromJson(decoded);
      // Nothing usable: drop it rather than leave it to fail the same way on
      // every launch.
      if (draft == null) await clear();
      return draft;
    } catch (error) {
      debugPrint('Failed to restore the practice draft: $error');
      await clear();
      return null;
    }
  }

  Future<void> write(PracticeDraft draft) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(draft.toJson()));
    } catch (error) {
      // A draft that cannot be saved must not interrupt the practice in
      // progress; it only means a kill would lose it.
      debugPrint('Failed to save the practice draft: $error');
    }
  }

  Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (error) {
      debugPrint('Failed to clear the practice draft: $error');
    }
  }
}
