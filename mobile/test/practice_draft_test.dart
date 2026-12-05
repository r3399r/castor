import 'package:castor_mobile/api/generated/models.dart';
import 'package:castor_mobile/core/practice_draft.dart';
import 'package:flutter_test/flutter_test.dart';

/// The in-progress practice set, round-tripped.
///
/// No web counterpart: the webapp inlines its `sessionStorage` draft in
/// `AdaptiveClient.tsx`. It is a file here, written by one build and read by
/// the next, so what matters is that a draft survives the trip and that a
/// damaged or outdated one is refused rather than thrown from inside a build
/// method.
QuestionDetail question({int id = 1, String type = 'SINGLE'}) => QuestionDetail(
  id: id,
  uuid: 'uuid-$id',
  subjectId: 7,
  isGroup: type == 'GROUP',
  type: type,
  content: '<p>1 + 1 = ?</p>',
  options: 'A|B|C|D',
  answer: 'B',
  difficulty: 5,
  adjustedDifficulty: 5.5,
  exam: const [],
  tag: const [],
  concept: const [],
  children: const [],
);

PracticeDraft draft({List<QuestionDetail>? questions}) => PracticeDraft(
  categoryId: 3,
  kindCode: 'admission',
  subjectId: 7,
  examIds: const [11, 12],
  conceptIds: const [21],
  tagIds: const [],
  optionByDimension: const {5: 50, 6: 61},
  target: 5,
  questions: questions ?? [question(), question(id: 2, type: 'MULTIPLE')],
  responseOffsets: const [0, 1],
  repliedAnswer: const {1: 'B', 2: 'OXOX'},
  replies: null,
  currentIndex: 1,
  pageTimeMs: const {0: 4200, 1: 900},
);

void main() {
  test('survives a round trip through JSON', () {
    final restored = PracticeDraft.fromJson(draft().toJson())!;

    expect(restored.categoryId, 3);
    expect(restored.kindCode, 'admission');
    expect(restored.subjectId, 7);
    expect(restored.examIds, [11, 12]);
    expect(restored.conceptIds, [21]);
    expect(restored.tagIds, isEmpty);
    // The int-keyed maps are the ones a JSON object cannot hold: its keys
    // are strings, so they are written as pairs.
    expect(restored.optionByDimension, {5: 50, 6: 61});
    expect(restored.repliedAnswer, {1: 'B', 2: 'OXOX'});
    expect(restored.pageTimeMs, {0: 4200, 1: 900});
    expect(restored.target, 5);
    expect(restored.currentIndex, 1);
    expect(restored.questions.map((q) => q.id), [1, 2]);
    // Including the answer key, which is what lets a restored set be marked
    // without re-drawing it.
    expect(restored.questions.first.answer, 'B');
    expect(restored.replies, isNull);
  });

  test('keeps a graded set graded', () {
    final graded = PracticeDraft(
      categoryId: null,
      kindCode: '',
      subjectId: 7,
      examIds: const [],
      conceptIds: const [],
      tagIds: const [],
      optionByDimension: const {},
      target: 1,
      questions: [question()],
      responseOffsets: const [0],
      repliedAnswer: const {1: 'B'},
      replies: const [
        PostApiReplyResponse(
          questionId: 1,
          repliedAnswer: 'B',
          correctAnswer: 'B',
          score: 10,
          awardedPoints: 12,
        ),
      ],
      currentIndex: 0,
      pageTimeMs: const {},
    );

    final restored = PracticeDraft.fromJson(graded.toJson())!;
    expect(restored.replies, hasLength(1));
    expect(restored.replies!.single.score, 10);
    expect(restored.replies!.single.awardedPoints, 12);
  });

  test('refuses a draft with no questions', () {
    // A draft is the drawn set; without one there is nothing to restore and
    // the settings screen is already the right place to land.
    expect(PracticeDraft.fromJson(draft(questions: const []).toJson()), isNull);
    expect(PracticeDraft.fromJson(const {}), isNull);
  });

  test('clamps a stored index that is past the end of the set', () {
    // A draft written by an older build, or one whose set was shortened.
    final json = draft().toJson()..['currentIndex'] = 99;
    expect(PracticeDraft.fromJson(json)!.currentIndex, 1);
  });

  test('falls back rather than throwing on fields of the wrong shape', () {
    // The file is on a device and can be from any past build. A cast that
    // threw here would make the practice screen unopenable until the app's
    // data was cleared.
    final json = draft().toJson()
      ..['categoryId'] = 'three'
      ..['kindCode'] = 42
      ..['target'] = null
      ..['examIds'] = 'nope'
      ..['optionByDimension'] = {'5': 50}
      ..['repliedAnswer'] = [
        ['1', 'B'],
      ]
      ..['currentIndex'] = 'first';

    final restored = PracticeDraft.fromJson(json)!;
    expect(restored.categoryId, isNull);
    expect(restored.kindCode, '');
    expect(restored.target, 5);
    expect(restored.examIds, isEmpty);
    expect(restored.optionByDimension, isEmpty);
    expect(restored.repliedAnswer, isEmpty);
    expect(restored.currentIndex, 0);
    // The questions are still there: one bad field must not cost the set.
    expect(restored.questions, hasLength(2));
  });
}
