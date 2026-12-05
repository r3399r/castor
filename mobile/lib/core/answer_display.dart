/// Turns a stored answer into something a user can read.
///
/// Ported from `webapp/lib/answerDisplay.ts`.
///
/// The `answer` column is written for scoring, not for reading: MULTIPLE is
/// an O/X mask over the options (`OXOOO`), FILL and CLOZE are one character
/// per blank (`901`, `CGAEIBDFHJ`), TRUE_FALSE is the literal
/// `True`/`False`. Printing those raw shows the user the database format
/// instead of their own answer.
///
/// Returns null when the stored value is already what the user picked, so a
/// caller can keep rendering it the way it always did. That matters for
/// SINGLE, where the answer is the option label itself and some older rows
/// hold markup that is still rendered as HTML.
String? readableAnswer(String? type, String? answer, String? options) {
  if (answer == null || answer.isEmpty) return null;

  if (type == 'TRUE_FALSE') {
    if (answer == 'True') return '是';
    if (answer == 'False') return '非';
    return null;
  }

  final labels = options?.split('|') ?? const <String>[];

  if (type == 'MULTIPLE') {
    // The mask is positional, so position i is option i. Falling back to
    // the position number keeps this readable for a row whose options are
    // missing, rather than printing the mask.
    final picked = <String>[];
    for (var i = 0; i < answer.length; i++) {
      if (answer[i] != 'O') continue;
      // An options column holding the empty string splits to [''], so
      // position 0 falls back like the positions after it rather than
      // rendering as nothing at all. (The webapp relies on `||` for this;
      // `isEmpty` is the explicit form of the same test.)
      final label = i < labels.length && labels[i].isNotEmpty
          ? labels[i]
          : '第 ${i + 1} 項';
      picked.add(label);
    }
    return picked.isNotEmpty ? picked.join('、') : '未選任何選項';
  }

  if (type == 'FILL' || type == 'CLOZE') {
    // One character per blank, in blank order -- the same storage shape for
    // both, which is why they share this branch. A character that is not an
    // option means that blank was left alone: the answer input fills
    // untouched blanks with a placeholder rather than shortening the
    // string, because its length is what decides how many blanks there are.
    return answer
        .split('')
        .map((char) {
          return labels.isEmpty || labels.contains(char) ? char : '－';
        })
        .join('、');
  }

  return null;
}

/// The Chinese label for a question type.
///
/// Lives here rather than in a screen because three of them print it (the
/// practice card, the history list and the wrong-question list) and a
/// fourth spelling of 選填題 would be a bug nobody reports.
///
/// Falls back to the raw value: the column is a varchar and the document
/// says a reader should not assume the six, so an unknown type shows what
/// the server actually said instead of an empty chip.
String questionTypeLabel(String type) =>
    const {
      'SINGLE': '單選題',
      'MULTIPLE': '多選題',
      'TRUE_FALSE': '是非題',
      'FILL': '選填題',
      'CLOZE': '填空題',
      'GROUP': '題組',
    }[type] ??
    type;
