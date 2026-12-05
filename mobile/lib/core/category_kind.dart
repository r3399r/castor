/// Laying categories out under the exam families the server defined.
///
/// Ported from `webapp/lib/categoryKind.ts`.
///
/// There is deliberately **no list of families in this file**. The codes,
/// the Chinese labels and the order all come from `GET /api/category/kind`,
/// so a fourth family is a backend change and this module keeps working
/// untouched. The webapp used to hold its own copy of three, which is
/// exactly why its national and licence cards were five disabled buttons:
/// the page had nowhere to put a kind it did not already know about.
///
/// [CategoryKind] is the generated type, from the `CategoryKind` schema in
/// `backend_new/openapi.json`, so this module cannot compile against a shape
/// the endpoint does not send.
library;

import '../api/generated/models.dart';

/// One family and the categories filed under it.
class CategoryGroup<T> {
  CategoryGroup(this.kind, this.categories);

  final CategoryKind kind;
  final List<T> categories;
}

/// Groups categories under the families, in the server's order.
///
/// Two properties worth keeping:
///
///  * **An empty family still gets a group.** The card or tab has to render
///    regardless, as 尚未開放; dropping it would make a family disappear
///    the moment its last category was deleted.
///  * **A category whose kind is in no family still gets one.** It can only
///    arrive from hand-run SQL, since the API validates writes against the
///    same catalogue -- but a row that renders under no heading at all is
///    the failure this whole feature exists to remove, so it is grouped
///    last under its own raw code rather than silently dropped.
List<CategoryGroup<T>> groupCategoriesByKind<T>(
  List<CategoryKind> kinds,
  List<T> categories,
  String Function(T) kindOf,
) {
  final ordered = [...kinds]
    ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  final groups = <String, CategoryGroup<T>>{
    for (final kind in ordered) kind.code: CategoryGroup<T>(kind, <T>[]),
  };

  for (final category in categories) {
    final code = kindOf(category);
    final existing = groups[code];
    if (existing != null) {
      existing.categories.add(category);
      continue;
    }
    // Unknown code: its own group, labelled with the code itself, appended
    // after the known families because the server did not rank it.
    groups[code] = CategoryGroup<T>(
      // `maxFinite` as an int is not a thing in Dart; this is the largest
      // exact integer a JS number could hold, which is the value the
      // webapp uses for the same purpose. Any sort order the server could
      // serve is below it.
      CategoryKind(code: code, name: code, sortOrder: 9007199254740991),
      <T>[category],
    );
  }

  return groups.values.toList();
}

/// The family whose panel is showing, given what the draft restored.
///
/// Returns the first family when the stored code names one the server no
/// longer serves, and an empty string before the catalogue has arrived -- so
/// the tab strip never highlights a tab that is not there.
String resolveActiveKind(List<CategoryKind> kinds, String active) {
  if (kinds.any((kind) => kind.code == active)) return active;
  final ordered = [...kinds]
    ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  return ordered.isEmpty ? '' : ordered.first.code;
}
