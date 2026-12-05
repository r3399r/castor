import 'package:castor_mobile/core/growth_stage.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/growthStage.test.ts`.

/// The five cells of one spirit's track, as the widget walks them.
List<GrowthStageState> track(int unlockedLevel, [int maxLevel = 5]) => [
  for (final level in const [1, 2, 3, 4, 5])
    growthStageState(level, unlockedLevel, maxLevel),
];

void main() {
  group('growthStageState', () {
    test('marks the level in progress and locks the ones above it', () {
      expect(track(3), const [
        GrowthStageState.reached,
        GrowthStageState.reached,
        GrowthStageState.growing,
        GrowthStageState.locked,
        GrowthStageState.locked,
      ]);
    });

    test('has nothing reached on a freshly hatched spirit', () {
      expect(track(1), const [
        GrowthStageState.growing,
        GrowthStageState.locked,
        GrowthStageState.locked,
        GrowthStageState.locked,
        GrowthStageState.locked,
      ]);
    });

    // The bug this function exists for. The top cell used to come out
    // growing, so the track read 培育中 with a progress bar while the card
    // beside it said 已完成 -- and the LV5 stage label could never render.
    test('calls the top level reached, not growing', () {
      expect(track(5), List.filled(5, GrowthStageState.reached));
      expect(growthStageState(5, 5, 5), GrowthStageState.reached);
    });

    test('still calls the second-to-top level growing', () {
      // The level below the top is the last one that really is in progress,
      // so the fix must not have shifted the boundary by one.
      expect(growthStageState(4, 4, 5), GrowthStageState.growing);
    });

    test('reads a level past the maximum as reached rather than locked', () {
      // Not expected from the API, but a restored draft or a stale response
      // could carry it, and a spirit the user owns must not render locked.
      expect(growthStageState(5, 6, 5), GrowthStageState.reached);
    });
  });
}
