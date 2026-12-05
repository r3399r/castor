import 'package:castor_mobile/api/generated/models.dart';
import 'package:castor_mobile/core/category_kind.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/categoryKind.test.ts`.

const kinds = [
  CategoryKind(code: 'admission', name: '入學考試', sortOrder: 1),
  CategoryKind(code: 'national', name: '公職考試', sortOrder: 2),
  CategoryKind(code: 'license', name: '專技證照', sortOrder: 3),
];

/// Only the three fields the grouping reads. The real [Category] carries
/// more, and nothing here should depend on the rest of it.
typedef Row = ({int id, String name, String kind});

Row category(int id, String name, String kind) =>
    (id: id, name: name, kind: kind);

/// Not named `group`: that is `flutter_test`'s own.
List<CategoryGroup<Row>> grouped(List<CategoryKind> kinds, List<Row> rows) =>
    groupCategoriesByKind(kinds, rows, (row) => row.kind);

void main() {
  group('groupCategoriesByKind', () {
    test(
      'groups in the order the server gave, not the order the rows arrived',
      () {
        final groups = grouped(kinds, [
          category(3, '律師執照', 'license'),
          category(1, '學測', 'admission'),
          category(2, '司法特考', 'national'),
        ]);

        expect(groups.map((g) => g.kind.code), [
          'admission',
          'national',
          'license',
        ]);
        expect(groups.map((g) => g.categories.map((c) => c.name).toList()), [
          ['學測'],
          ['司法特考'],
          ['律師執照'],
        ]);
      },
    );

    test('sorts by sortOrder rather than trusting the list', () {
      final shuffled = [kinds[2], kinds[0], kinds[1]];
      expect(grouped(shuffled, const []).map((g) => g.kind.code), [
        'admission',
        'national',
        'license',
      ]);
    });

    // The card or tab still has to render, as 尚未開放 -- which is the state
    // the national and licence families are in today.
    test('keeps a family with no categories', () {
      final groups = grouped(kinds, [category(1, '學測', 'admission')]);
      expect(groups, hasLength(3));
      expect(groups[1].categories, isEmpty);
      expect(groups[2].categories, isEmpty);
    });

    test(
      'adds a family for a code the server did not serve, rather than dropping the row',
      () {
        final groups = grouped(kinds, [
          category(1, '學測', 'admission'),
          category(9, '研究所', 'postgraduate'),
        ]);

        expect(groups, hasLength(4));
        final orphan = groups[3];
        expect(orphan.kind.code, 'postgraduate');
        // Labelled with the raw code: there is no name to print, and printing
        // nothing would hide the row.
        expect(orphan.kind.name, 'postgraduate');
        expect(orphan.categories.map((c) => c.name), ['研究所']);
      },
    );

    test('returns nothing before the catalogue has arrived', () {
      expect(grouped(const [], const []), isEmpty);
    });

    test('still shows categories when the catalogue failed to load', () {
      final groups = grouped(const [], [category(1, '學測', 'admission')]);
      expect(groups.map((g) => g.kind.code), ['admission']);
      expect(groups.first.categories, hasLength(1));
    });
  });

  group('resolveActiveKind', () {
    test('keeps a code the server serves', () {
      expect(resolveActiveKind(kinds, 'license'), 'license');
    });

    // A draft saved before a family was renamed or removed.
    test('falls back to the first family for a code that is gone', () {
      expect(resolveActiveKind(kinds, 'postgraduate'), 'admission');
    });

    test('falls back to the first by sortOrder, not by list position', () {
      expect(
        resolveActiveKind([kinds[2], kinds[1], kinds[0]], ''),
        'admission',
      );
    });

    test(
      'is empty before the catalogue has arrived, so no tab is highlighted',
      () {
        expect(resolveActiveKind(const [], 'admission'), '');
      },
    );
  });
}
