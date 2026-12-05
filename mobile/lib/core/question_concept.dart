import '../api/generated/models.dart';

/// The concepts a 題組's header should print, given that its sub-questions
/// now print their own.
///
/// Ported from `webapp/lib/questionConcept.ts`.
///
/// A group's parent row carries the *union* of its own concepts and every
/// child's (see `createOneQuestion` -- the merge is what keeps the concept
/// filters, which all require `parent_id IS NULL`, able to find the group at
/// all). So printing the parent's set in the header and each child's on the
/// child would show most concepts twice: once up top and once beside the
/// sub-question it came from.
///
/// Subtracting what the children claim splits the two cleanly. The header
/// keeps the concepts the group tests as a whole -- the ones no single
/// sub-question was tagged with -- and each sub-question keeps its own.
///
/// A 題組 authored before 2026-11-22 has no per-child concepts, so nothing
/// is claimed and this returns the parent's set unchanged: those cards read
/// exactly as they always did.
///
/// `backend_new/src/lib/questionConcept.ts` applies the same split to decide
/// which concepts an answer credits in `user_concept_stat`. The two are
/// deliberately the same rule: what a reader is told a sub-question tests,
/// and what answering it moves, should not be two different answers. They
/// are separate files because the three packages share no code, so a change
/// to one belongs in all of them -- this file is now the third.
///
/// Both lists are typed `QuestionDetailConceptItem` because the generator
/// gave the parent's `concept` and a child's the same class: the two schemas
/// are identical, so they are one shape, and that is what lets this function
/// take either.
List<QuestionDetailConceptItem> groupLevelConcepts(
  List<QuestionDetailConceptItem> parentConcepts,
  List<QuestionDetailChild> children,
) {
  final claimed = <int>{
    for (final child in children)
      for (final concept in child.concept) concept.id,
  };
  return parentConcepts
      .where((concept) => !claimed.contains(concept.id))
      .toList();
}

/// How a concept chip reads: `群組-觀念`, or the bare name when the two are
/// the same.
///
/// Stated once because four screens print it and a concept group holding one
/// concept would otherwise read as 等差數列-等差數列 on whichever of them
/// forgot the check.
String conceptLabel(QuestionDetailConceptItem concept) =>
    concept.conceptGroup.name == concept.name
    ? concept.name
    : '${concept.conceptGroup.name}-${concept.name}';
