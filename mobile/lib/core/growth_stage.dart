/// Which of three states one cell of the growth track is in.
///
/// Ported from `webapp/lib/growthStage.ts`. A pure function rather than
/// three conditionals inside the widget, because getting it wrong is
/// invisible: the widget renders, nothing throws, and the only symptom is a
/// caption that contradicts the card beside it.
enum GrowthStageState {
  /// Not reached: the track shows the shared locked egg.
  locked,

  /// Reached, and still earning XP toward the next one.
  growing,

  /// Reached and done with: the track shows the stage's own label.
  reached,
}

/// `level` is the cell, `unlockedLevel` the spirit's own level.
///
/// The top level is [GrowthStageState.reached], never
/// [GrowthStageState.growing] -- arriving at it finishes the spirit, and
/// there is no next level to earn XP toward. That case was wrong on the web
/// until 2026-11-21: `level == unlockedLevel` alone decided, so the last
/// cell read 培育中 with a full progress bar under it while the status card
/// next to it said 已完成. It showed only at LV5, which is the screen that
/// unlocks the donation, and it also meant the LV5 stage label (綻放 for
/// every species) could never render.
GrowthStageState growthStageState(int level, int unlockedLevel, int maxLevel) {
  if (level > unlockedLevel) return GrowthStageState.locked;
  if (level == unlockedLevel && unlockedLevel < maxLevel) {
    return GrowthStageState.growing;
  }
  return GrowthStageState.reached;
}
