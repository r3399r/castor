import 'package:castor_mobile/core/guardian_artwork.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/guardianArtwork.test.ts`.
void main() {
  group('spiritImagePath', () {
    test('names the file for the spirit and level', () {
      expect(
        spiritImagePath('cat', 3),
        '/illustrations/guardians/cat/lv3.webp',
      );
    });

    test('clamps to the five levels that have artwork', () {
      // A level outside 1-5 is not a bug to surface as a broken image: the
      // caller passes whatever `user_guardian.level` holds.
      expect(
        spiritImagePath('cat', 0),
        '/illustrations/guardians/cat/lv1.webp',
      );
      expect(
        spiritImagePath('cat', -4),
        '/illustrations/guardians/cat/lv1.webp',
      );
      expect(
        spiritImagePath('cat', 5),
        '/illustrations/guardians/cat/lv5.webp',
      );
      expect(
        spiritImagePath('cat', 99),
        '/illustrations/guardians/cat/lv5.webp',
      );
    });

    test('has no path for a code the catalogue does not draw', () {
      expect(spiritImagePath('forest', 1), isNull);
      expect(spiritImagePath('', 1), isNull);
    });
  });

  group('artworkFor', () {
    test('resolves a guardian.code to the species of the same name', () {
      // The codes name the species drawn since 2026-11-21, so this is a
      // lookup with a membership check -- which is what let the webapp
      // delete its artworkByCode table.
      expect(
        artworkFor('penguin')?.artwork,
        '/illustrations/guardians/penguin',
      );
      expect(artworkFor('fennec')?.artwork, '/illustrations/guardians/fennec');
    });

    test('answers null for a code the catalogue does not draw', () {
      // Not a bug to surface: a row may exist before its artwork ships, and
      // every caller falls back to the locked egg. 'forest' is deliberate
      // -- it is what the forest egg's code used to be, and nothing should
      // resolve it any more.
      expect(artworkFor('forest'), isNull);
      expect(artworkFor('vip'), isNull);
      expect(artworkFor(''), isNull);
    });

    test('refuses a catalogue entry that has no artwork', () {
      // Guards the one hazard a plain membership test allows: naming a
      // species whose files are not shipped, so [spiritImagePath] returns
      // null while the caller believes there is a picture.
      for (final entry in spiritCatalog.entries) {
        if (entry.value.artwork == null) {
          expect(artworkFor(entry.key), isNull, reason: entry.key);
        }
      }
    });
  });

  group('the catalogue', () {
    test('gives every drawn spirit a name and five stage labels', () {
      for (final entry in spiritCatalog.entries) {
        expect(entry.value.name, isNotEmpty, reason: entry.key);
        // The stage labels are indexed by level, so a drawn spirit with
        // fewer than five would render an empty caption at some level.
        if (entry.value.artwork != null) {
          expect(entry.value.stages, hasLength(5), reason: entry.key);
        }
      }
    });

    test('points each artwork path at its own species directory', () {
      for (final entry in spiritCatalog.entries) {
        final artwork = entry.value.artwork;
        if (artwork != null) {
          expect(
            artwork,
            '/illustrations/guardians/${entry.key}',
            reason: entry.key,
          );
        }
      }
    });
  });

  test('the locked egg is one shared file', () {
    // Locked eggs must never reveal future character artwork -- a
    // requirement in AGENTS.md, and the reason this is one constant rather
    // than a per-species placeholder.
    expect(kLockedEggPath, '/images/locked-egg.webp');
    expect(kMaxGuardianLevel, 5);
  });
}
