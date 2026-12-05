import 'package:castor_mobile/api/generated/models.dart';
import 'package:castor_mobile/core/question_concept.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/questionConcept.test.ts`, plus [conceptLabel],
/// which the web keeps inline in each card.

QuestionDetailConceptItem concept(int id, String name, {String group = '群組'}) =>
    QuestionDetailConceptItem(
      id: id,
      name: name,
      conceptGroup: NamedRef(id: 1, name: group),
    );

/// Only `concept` matters to the function; the rest is what the API happens
/// to send with a sub-question.
QuestionDetailChild child([
  List<QuestionDetailConceptItem> concepts = const [],
]) => QuestionDetailChild(
  id: 1,
  type: 'SINGLE',
  difficulty: 5,
  adjustedDifficulty: 5,
  concept: concepts,
);

void main() {
  group('groupLevelConcepts', () {
    test('returns the parent set unchanged when no child claims anything', () {
      final parent = [concept(1, '極限'), concept(2, '導函數')];

      expect(groupLevelConcepts(parent, [child(), child()]), parent);
    });

    test('returns the parent set unchanged for a standalone question', () {
      final parent = [concept(1, '極限')];

      expect(groupLevelConcepts(parent, const []), parent);
    });

    test('drops a concept a sub-question prints for itself', () {
      final parent = [concept(1, '極限'), concept(2, '導函數'), concept(3, '積分')];

      final left = groupLevelConcepts(parent, [
        child([concept(2, '導函數')]),
      ]);

      expect(left.map((c) => c.id), [1, 3]);
    });

    test('drops a concept claimed by any child, not only the first', () {
      final parent = [concept(1, '極限'), concept(2, '導函數'), concept(3, '積分')];

      final left = groupLevelConcepts(parent, [
        child([concept(3, '積分')]),
        child([concept(1, '極限')]),
      ]);

      expect(left.map((c) => c.id), [2]);
    });

    test('empties the header when the children claim every concept', () {
      final parent = [concept(1, '極限'), concept(2, '導函數')];

      expect(
        groupLevelConcepts(parent, [
          child([concept(1, '極限')]),
          child([concept(2, '導函數')]),
        ]),
        isEmpty,
      );
    });

    // The parent holds the union of its own and the children's, so a child
    // concept missing from the parent should not happen. If a hand-written
    // row makes it happen anyway, the child's own chip still shows it --
    // this function only ever removes from the header, never adds.
    test('ignores a child concept the parent does not carry', () {
      final parent = [concept(1, '極限')];

      expect(
        groupLevelConcepts(parent, [
          child([concept(9, '矩陣')]),
        ]),
        parent,
      );
    });
  });

  group('conceptLabel', () {
    test('prints the group and the concept', () {
      expect(conceptLabel(concept(1, '等差數列', group: '數列')), '數列-等差數列');
    });

    test(
      'prints the name once when a group holds one concept of its own name',
      () {
        // 等差數列-等差數列 is what every card that forgot this check printed.
        expect(conceptLabel(concept(1, '等差數列', group: '等差數列')), '等差數列');
      },
    );
  });
}
