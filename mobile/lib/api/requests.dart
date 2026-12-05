/// Request bodies and query strings -- the only API shapes in this app that
/// nothing checks.
///
/// **Why these are hand-written.** `backend_new/openapi.json` describes
/// responses only. Query parameters and request bodies are validated by
/// `@hono/zod-validator`, which the generator on that side cannot read, so
/// covering them means moving every validator call site in the backend onto
/// `hono-openapi`'s own `validator` -- which also changes the 400 body an
/// invalid request gets. Until then these are copies, and
/// `webapp/types/api.ts` says the same of its own two. Flagged to the author
/// in `mobile/README.md`.
///
/// **Why they are in one file rather than at the call sites.** The webapp's
/// bodies are object literals inside the components that send them, and that
/// is survivable there because the components are a few hundred lines and
/// next to each other. Here the same literal would be inside a widget
/// hundreds of lines from the next one, and an undescribed shape that is
/// also scattered is a shape nobody can audit against the backend. One file
/// can be read beside `backend_new/src/routes/*.ts` in a single sitting.
///
/// Every function returns a plain JSON structure for `CastorApi`'s `body` or
/// `query`. The comments record what the backend does with a missing field,
/// because in several places omitting it and sending it empty are different
/// requests.
library;

import 'api_client.dart';

/// One answer in a submitted batch.
///
/// `POST /api/reply` takes an array of these, and one request is one
/// submitted batch: every reply in it shares a `repliedAt`, which is what
/// groups them into a history row. So a batch must be sent as a single call,
/// never as one call per question -- that would file each answer as its own
/// history row and break the grouping the whole history screen is built on.
class ReplyEntry {
  const ReplyEntry({
    required this.questionId,
    required this.repliedAnswer,
    this.durationMs,
  });

  final int questionId;
  final String repliedAnswer;

  /// How long the user spent on the question. Feeds the per-subject median
  /// that the points time-weight reads, so a batch sent without it is
  /// scored as if it took no time.
  final int? durationMs;

  Map<String, Object?> toJson() => {
    'questionId': questionId,
    'repliedAnswer': repliedAnswer,
    if (durationMs != null) 'durationMs': durationMs,
  };
}

List<Map<String, Object?>> replyBody(List<ReplyEntry> entries) =>
    entries.map((entry) => entry.toJson()).toList();

/// `PUT /api/user/me` -- the display name.
Map<String, Object?> userNameBody(String name) => {'name': name};

/// `POST /api/store/redeem` -- buy an egg with points.
///
/// `speciesId` is the `guardian.id` the store listing came back with, not a
/// code: the server looks up the row's point cost and its
/// `requires_subscription` for itself.
Map<String, Object?> redeemBody(int speciesId) => {'speciesId': speciesId};

/// `POST /api/guardian/{id}/invest` -- spend points as XP.
///
/// The spend is always the full `points`; the growth bonus is extra XP, not
/// a discount, and the server computes it from its own rate and its own view
/// of entitlement.
Map<String, Object?> investBody(int points) => {'points': points};

/// `POST /api/donation` -- commit a finished LV5 guardian to an
/// organization.
///
/// `categoryId` is sent **only** when the guardian has no category of its
/// own, which today means the VIP egg. For any other guardian the only legal
/// value is its own category, so omitting it keeps this client from having
/// to be right about it.
Map<String, Object?> donationBody({
  required int userGuardianId,
  required int organizationId,
  int? categoryId,
}) => {
  'userGuardianId': userGuardianId,
  'organizationId': organizationId,
  if (categoryId != null) 'categoryId': categoryId,
};

/// `PUT /api/wrong-question/{id}/note` -- the user's own note.
///
/// `null` clears it, which is why the parameter is nullable rather than
/// absent: an empty string would store an empty note.
Map<String, Object?> wrongQuestionNoteBody(String? note) => {'note': note};

/// `POST /api/question-report` -- 問題回報 from a question card.
///
/// `detail` is omitted rather than sent empty: the server's schema takes an
/// optional non-empty string, so `''` would be a 400 on a field the user
/// deliberately left blank. It is required when `kind` is `OTHER`, and the
/// dialog enforces that before calling this.
Map<String, Object?> questionReportBody({
  required int questionId,
  required String kind,
  String? detail,
}) => {
  'questionId': questionId,
  'kind': kind,
  if (detail != null && detail.trim().isNotEmpty) 'detail': detail.trim(),
};

/// `POST /api/payment/checkout` -- start a purchase.
///
/// `method` is omitted for the recurring plan, where it is meaningless, and
/// required for a pass: the backend refuses one without it rather than
/// guessing, because the order's expiry parameter depends on which method it
/// is.
Map<String, Object?> checkoutBody({required String plan, String? method}) => {
  'plan': plan,
  if (method != null) 'method': method,
};

/// `POST /api/user/sync` and `POST /api/subscription/cancel` both take an
/// empty object. Named so a reader does not have to wonder whether something
/// was forgotten.
const Map<String, Object?> emptyBody = {};

// ---------------------------------------------------------------------------
// Query strings
// ---------------------------------------------------------------------------

/// High enough to fetch every row in one page -- there is no realistic
/// dataset near this size yet. The webapp's `ALL_ITEMS_LIMIT`.
const int allItemsLimit = 1000;

/// A comma-separated id list, or null when nothing is selected.
///
/// Null and the empty string are **different requests**: `examIds=` reaches
/// the backend's validator as an empty string and fails it, while an absent
/// parameter means "no filter". Every multi-select filter on the practice
/// screen goes through this.
String? idList(Iterable<int> ids) {
  final list = ids.toList();
  return list.isEmpty ? null : list.join(',');
}

/// `GET /api/question/count` and `GET /api/question/adaptive` share their
/// filters, and the count is what the start button is enabled by -- so the
/// two must be built the same way or the screen offers questions the draw
/// cannot find.
Map<String, Object?> practiceFilterQuery({
  required int subjectId,
  required Iterable<int> examIds,
  required Iterable<int> conceptIds,
  required Iterable<int> tagIds,
  int? count,
}) => {
  'subjectId': subjectId,
  'examIds': idList(examIds),
  'conceptIds': idList(conceptIds),
  'tagIds': idList(tagIds),
  if (count != null) 'count': count,
};

/// `GET /api/reply` and `GET /api/wrong-question` share their filters.
///
/// Both lists on the 作答記錄 screen send this, built from one selection, so
/// the two tabs cannot disagree about what is being filtered.
///
/// `categoryId` is sent **only when no subject is chosen**. A subject already
/// implies its category, so sending both would just make the backend resolve
/// the same subject set twice for no extra filtering -- and it is how the
/// webapp builds the same request.
Map<String, Object?> replyFilterQuery({
  required int page,
  int? categoryId,
  int? subjectId,
  Iterable<int> examIds = const [],
  Iterable<int> tagIds = const [],
}) => {
  ...pageQuery(page),
  if (subjectId == null) 'categoryId': categoryId,
  'subjectId': subjectId,
  'examIds': idList(examIds),
  'tagIds': idList(tagIds),
};

/// One page of a paginated listing, from a 1-based page number.
///
/// **Every paginated endpoint in this backend takes `limit` and `offset`,
/// not `page`.** The responses carry `paginate.page`, which is why the
/// mistake is easy to make in this direction; the validators
/// (`backend_new/src/routes/*.ts`) only ever read `limit` and `offset`, and
/// an unknown `page` parameter is dropped silently, so getting this wrong
/// returns page one for ever rather than failing.
///
/// Page one omits `offset` entirely rather than sending `offset=0`. Same
/// rows either way; it matches what the webapp sends, which is what makes
/// the two clients' requests comparable in a log.
Map<String, Object?> pageQuery(int page, {int limit = ApiClient.limit}) => {
  'limit': limit,
  if (page > 1) 'offset': (page - 1) * limit,
};
