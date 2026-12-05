import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/api_error.dart';
import '../api/generated/models.dart';
import '../auth/auth_controller.dart';
import '../core/beta.dart';
import '../core/number_format.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/remote_svg.dart';
import '../widgets/ui.dart';

/// 學習分析 -- `webapp/app/analysis/AnalysisClient.tsx`.
///
/// Two halves. The free one -- the three counters, the activity heatmap and
/// the current mastery per subject -- comes from `GET /user/history` and
/// `GET /user/stats`. The paid one -- the progress curve, the forgetting risk
/// and the speed comparison -- comes from the single
/// `GET /analysis/overview`, which is also **the source of truth for
/// entitlement**: a cancelled subscription stays entitled until the period
/// it paid for runs out, and only the server knows that.
class AnalysisPage extends StatefulWidget {
  const AnalysisPage({super.key});

  @override
  State<AnalysisPage> createState() => _AnalysisPageState();
}

/// The ranges the curve offers. The widest is what the overview request asks
/// the server for, so the two must be widened together.
const _dateRanges = <(String, int)>[('30天', 30), ('90天', 90)];
final int _progressDays = _dateRanges
    .map((range) => range.$2)
    .reduce((a, b) => a > b ? a : b);

/// How far back the speed comparison samples. Unrelated to the curve's range
/// tabs -- it is not something the user switches.
const _speedDays = 90;

/// The series hues, in order of use. Seven, so a user with six subjects gets
/// six distinguishable lines and the seventh wraps.
const _seriesColors = <Color>[
  Color(0xFF397365),
  Color(0xFFA66D58),
  Color(0xFF718666),
  Color(0xFFB38A4A),
  Color(0xFF6C7F88),
  Color(0xFF8D6B78),
  Color(0xFF567E78),
];

class _AnalysisPageState extends State<AnalysisPage> {
  GetApiUserHistoryResponse? _history;
  List<GetApiUserStatsResponse>? _stats;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AuthController>().api;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        api.getApiUserStats(),
        api.getApiUserHistory(),
      ]);
      if (!mounted) return;
      setState(() {
        _stats = results[0] as List<GetApiUserStatsResponse>;
        _history = results[1] as GetApiUserHistoryResponse;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '無法載入學習資料，請確認已登入。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AppShell(
    onRefresh: _load,
    child: AuthGuard(child: PageBody(child: _body())),
  );

  Widget _body() {
    if (_loading && _history == null) return const LoadingState();
    if (_error != null) {
      return ErrorStateView(message: _error!, onRetry: _load);
    }

    final history = _history;
    final stats = _stats;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x6,
      children: [
        if (history != null) ...[
          const PageHeading(title: '學習分析', subtitle: '掌握練習成果，看見每一次進步'),
          _SummaryRow(history: history),
          SpiritPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x4,
              children: [
                const SectionHeading(title: '學習熱點圖'),
                _Heatmap(activity: history.activityMap),
              ],
            ),
          ),
        ],
        const _ProSections(),
        if (stats != null && stats.isNotEmpty) ...[
          const SectionHeading(title: '當前熟練度'),
          for (final stat in stats) _SubjectCard(stat: stat),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// The three counters
// ---------------------------------------------------------------------------

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.history});

  final GetApiUserHistoryResponse history;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: SpiritSpace.x3,
    children: [
      Row(
        spacing: SpiritSpace.x3,
        children: [
          Expanded(
            child: _StatCard(
              label: '總刷題數',
              value: formatNumber(history.totalAttempts),
              unit: '題',
              icon: '/icon-total-questions.svg',
              tint: SpiritColors.goldSoft,
            ),
          ),
          Expanded(
            child: _StatCard(
              label: '連續天數',
              value: formatNumber(history.streakDays),
              unit: '天',
              icon: '/icon-streak-days.svg',
              tint: SpiritColors.successSoft,
            ),
          ),
        ],
      ),
      _StatCard(
        label: '總得分率',
        value: '${history.overallAccuracy.round()}',
        unit: '%',
        sub: '平均正確率',
        icon: '/icon-accuracy.svg',
        tint: SpiritColors.dangerSoft,
      ),
    ],
  );
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.unit,
    required this.icon,
    required this.tint,
    this.sub,
  });

  final String label;
  final String value;
  final String unit;
  final String icon;
  final Color tint;
  final String? sub;

  @override
  Widget build(BuildContext context) => SpiritCard(
    color: tint,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x1,
            children: [
              Text(label, style: Theme.of(context).textTheme.labelSmall),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                spacing: 2,
                children: [
                  Text(
                    value,
                    style: const TextStyle(
                      fontSize: SpiritText.title,
                      fontWeight: FontWeight.w800,
                      color: SpiritColors.forest,
                    ),
                  ),
                  Text(unit, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
              if (sub != null)
                Text(sub!, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
        // Decorative, so it draws nothing while loading and nothing on
        // failure -- the number beside it carries the meaning.
        RemoteSvg(path: icon, size: 32),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// 學習熱點圖
// ---------------------------------------------------------------------------

/// A year of practice, a square a day.
///
/// Drawn here rather than taken from a package, unlike the web's
/// `react-activity-calendar`: the whole widget is a wrap of coloured boxes
/// in week columns, and a dependency for that would be more code to keep
/// than the thing it replaces.
///
/// Scrolls horizontally and starts at today, which is the opposite of the
/// web's full-width grid: 53 columns do not fit a phone, and the recent
/// weeks are the ones being read.
class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.activity});

  final List<GetApiUserHistoryResponseActivityMapItem> activity;

  /// The five steps, lightest to darkest -- the web's own scale.
  static const _levels = <Color>[
    Color(0xFFEAE6DC),
    Color(0xFFC9D7C3),
    Color(0xFF97B092),
    Color(0xFF62856B),
    Color(0xFF315B50),
  ];

  static const _days = 365;
  static const _box = 11.0;
  static const _gap = 3.0;

  /// Which of the five steps a day's count falls in, as quartiles of the
  /// busiest day. Zero is its own step, because 「nothing」 is not 「a
  /// little」.
  static int _level(int count, int max) {
    if (count == 0) return 0;
    if (count <= (max * 0.25).ceil()) return 1;
    if (count <= (max * 0.5).ceil()) return 2;
    if (count <= (max * 0.75).ceil()) return 3;
    return 4;
  }

  @override
  Widget build(BuildContext context) {
    final counts = {for (final day in activity) day.date: day.count};
    final max = counts.values.fold(1, (a, b) => a > b ? a : b);

    // Taipei, like every other date in this app: a day boundary read in
    // the device's own zone would move a late-night session into the wrong
    // square for anyone travelling.
    final today = taipeiToday();
    final start = today.subtract(const Duration(days: _days - 1));

    // Whole weeks, starting on a Sunday, so the seven rows line up with
    // the weekday labels. `weekday` is 7 for Sunday in Dart.
    final leading = start.weekday % 7;
    final columns = <List<DateTime?>>[];
    var column = <DateTime?>[for (var i = 0; i < leading; i++) null];
    for (
      var day = start;
      !day.isAfter(today);
      day = day.add(const Duration(days: 1))
    ) {
      column.add(day);
      if (column.length == 7) {
        columns.add(column);
        column = <DateTime?>[];
      }
    }
    if (column.isNotEmpty) columns.add(column);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x2,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          child: Row(
            spacing: _gap,
            children: [
              for (final week in columns)
                Column(
                  spacing: _gap,
                  children: [
                    for (var row = 0; row < 7; row++)
                      if (row < week.length && week[row] != null)
                        _Day(
                          date: week[row]!,
                          count: counts[_isoDate(week[row]!)] ?? 0,
                          max: max,
                        )
                      else
                        const SizedBox(width: _box, height: _box),
                  ],
                ),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: SpiritSpace.x1,
          children: [
            Text('少', style: Theme.of(context).textTheme.labelSmall),
            for (final color in _levels)
              Container(
                width: _box,
                height: _box,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            Text('多', style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ],
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({required this.date, required this.count, required this.max});

  final DateTime date;
  final int count;
  final int max;

  @override
  Widget build(BuildContext context) => Tooltip(
    // The web shows this on hover; a phone has long-press, which is what
    // `Tooltip` listens for. Without it a square is unreadable -- the
    // colour says "a lot" but never how many.
    message: '${_isoDate(date)}：$count 題',
    child: Container(
      width: _Heatmap._box,
      height: _Heatmap._box,
      decoration: BoxDecoration(
        color: _Heatmap._levels[_Heatmap._level(count, max)],
        borderRadius: BorderRadius.circular(2),
      ),
    ),
  );
}

String _isoDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

// ---------------------------------------------------------------------------
// 當前熟練度
// ---------------------------------------------------------------------------

/// A mastery figure, to two decimals, without trailing zeros.
///
/// `Math.round(x * 100) / 100` on the web prints `7`, `7.5` and `7.25`,
/// because JavaScript has one number type. Dart's double prints `7.0`, so
/// the zeros are trimmed here instead -- a column of `7.00` beside `7.25`
/// reads as more precision than the figure has.
String _mastery(double value) {
  final rounded = (value * 100).round() / 100;
  var text = rounded.toStringAsFixed(2);
  if (text.endsWith('0')) text = text.substring(0, text.length - 1);
  if (text.endsWith('.0')) text = text.substring(0, text.length - 2);
  if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  return text;
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({required this.stat});

  final GetApiUserStatsResponse stat;

  @override
  Widget build(BuildContext context) {
    final groups = stat.conceptGroup;
    final questions = groups.fold<int>(
      0,
      (sum, group) => sum + group.numberOfQuestions,
    );
    // Weighted by question count, not a flat mean: a concept group with two
    // questions must not pull the subject's average as hard as one with
    // two hundred.
    final average = questions == 0
        ? 0.0
        : groups.fold<double>(
                0,
                (sum, group) => sum + group.mastery * group.numberOfQuestions,
              ) /
              questions;

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          if (stat.category.isNotEmpty)
            Wrap(
              spacing: SpiritSpace.x1,
              runSpacing: SpiritSpace.x1,
              children: [
                for (final category in stat.category)
                  SpiritChip(category.name, tone: ChipTone.type),
              ],
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  stat.name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (groups.isNotEmpty)
                Text.rich(
                  TextSpan(
                    style: Theme.of(context).textTheme.labelSmall,
                    children: [
                      const TextSpan(text: '平均 '),
                      TextSpan(
                        text: average.toStringAsFixed(2),
                        style: const TextStyle(
                          fontSize: SpiritText.body,
                          fontWeight: FontWeight.w700,
                          color: SpiritColors.teal,
                        ),
                      ),
                      const TextSpan(text: ' / 10'),
                    ],
                  ),
                ),
            ],
          ),
          if (groups.isEmpty)
            Text('尚無觀念熟練度資料', style: Theme.of(context).textTheme.bodySmall)
          else ...[
            const Divider(color: SpiritColors.line, height: 1),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '觀念',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                Text('熟練度 / 10', style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
            for (final group in groups)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: SpiritSpace.x1,
                children: [
                  Row(
                    spacing: SpiritSpace.x3,
                    children: [
                      Expanded(
                        child: Text(
                          group.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: SpiritText.small,
                            color: SpiritColors.inkSoft,
                          ),
                        ),
                      ),
                      Text(
                        _mastery(group.mastery),
                        style: const TextStyle(
                          fontSize: SpiritText.small,
                          fontWeight: FontWeight.w600,
                          color: SpiritColors.teal,
                        ),
                      ),
                    ],
                  ),
                  SpiritProgress(
                    value: group.mastery,
                    max: 10,
                    label: '${group.name} 熟練度',
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The subscriber-only section
// ---------------------------------------------------------------------------

/// Owns the one request and the one entitlement decision for the whole
/// subscriber-only section.
///
/// The three cards below are presentational, so there is no way for them to
/// drift into fetching separately again.
class _ProSections extends StatefulWidget {
  const _ProSections();

  @override
  State<_ProSections> createState() => _ProSectionsState();
}

class _ProSectionsState extends State<_ProSections> {
  GetApiAnalysisOverviewResponse? _data;
  bool? _entitled;
  bool _failed = false;
  bool _requested = false;

  @override
  Widget build(BuildContext context) {
    // `resolveEntitlement` only to know whether to *ask*: the answer that
    // decides what is shown is the endpoint's own, below. Under beta this
    // is true straight away, so the request goes out without waiting for a
    // sync it no longer depends on.
    final access = resolveEntitlement(
      context.watch<AuthController>().entitlementInput,
    );

    if (access != null && !_requested) {
      _requested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }

    // null means sync, or the entitlement request, has not answered yet. It
    // is not the same as 「not subscribed」, so the locked cards must not
    // flash.
    if (access == null || _entitled == null) return const SizedBox.shrink();

    if (_entitled == false) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x4,
        children: [
          _LockedCard(
            title: '進步曲線',
            blurb: '訂閱後可看見整體與各科熟練度隨時間的變化，掌握自己是否真的在進步。',
          ),
          _LockedCard(title: '遺忘風險提示', blurb: '訂閱後可看見哪些觀念正在被遺忘，並依急迫度排出優先複習順序。'),
          _LockedCard(
            title: '答題速度分析',
            blurb: '訂閱後可比較你在每個科目的答題速度與平台中位數，看出哪一科想太久。',
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        _ProgressCard(progress: _data?.progress, failed: _failed),
        _ForgettingRiskCard(items: _data?.forgettingRisk, failed: _failed),
        _SpeedCard(items: _data?.speed, failed: _failed),
      ],
    );
  }

  Future<void> _load() async {
    final api = context.read<AuthController>().api;
    try {
      final overview = await api.getApiAnalysisOverview(
        query: {
          'speedDays': _speedDays,
          'riskLimit': 10,
          'progressDays': _progressDays,
        },
      );
      if (!mounted) return;
      setState(() {
        _data = overview;
        _entitled = true;
      });
    } on ApiError catch (error) {
      if (!mounted) return;
      // The analysis endpoint is the source of truth for entitlement. In
      // particular, a cancelled subscription remains entitled until its
      // period ends even though its billing state is no longer active.
      if (error.status == 403) {
        setState(() => _entitled = false);
        return;
      }
      // A server failure is not evidence that the user is free. Keep the
      // cards visible and let their own error state offer a retry instead
      // of wrongly showing an upgrade prompt.
      setState(() {
        _entitled = true;
        _failed = true;
      });
    } catch (_) {
      // Same reasoning for a network failure, which on a phone is the
      // common one.
      if (mounted) {
        setState(() {
          _entitled = true;
          _failed = true;
        });
      }
    }
  }
}

class _LockedCard extends StatelessWidget {
  const _LockedCard({required this.title, required this.blurb});

  final String title;
  final String blurb;

  @override
  Widget build(BuildContext context) => SpiritPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x3,
      children: [
        SectionHeading(title: title),
        Text(
          blurb,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
        ),
        SpiritButton(
          label: '查看訂閱方案',
          size: SpiritButtonSize.sm,
          onPressed: () => context.go(Routes.subscription),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// 進步曲線
// ---------------------------------------------------------------------------

class _Series {
  const _Series(this.name, this.color, this.data);

  final String name;
  final Color color;
  final List<DailyMastery> data;
}

class _ProgressCard extends StatefulWidget {
  const _ProgressCard({required this.progress, required this.failed});

  final GetApiAnalysisOverviewResponseProgress? progress;
  final bool failed;

  @override
  State<_ProgressCard> createState() => _ProgressCardState();
}

enum _ViewMode { overall, subjects }

class _ProgressCardState extends State<_ProgressCard> {
  int _rangeDays = 90;
  _ViewMode _mode = _ViewMode.overall;
  final _hidden = <String>{};

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          const SectionHeading(title: '進步曲線'),
          _TabGroup<_ViewMode>(
            value: _mode,
            onChanged: (mode) => setState(() {
              _mode = mode;
              _hidden.clear();
            }),
            options: const [
              (value: _ViewMode.overall, label: '整體'),
              (value: _ViewMode.subjects, label: '各科'),
            ],
          ),
          _TabGroup<int>(
            value: _rangeDays,
            onChanged: (days) => setState(() => _rangeDays = days),
            options: [
              for (final (label, days) in _dateRanges)
                (value: days, label: label),
            ],
          ),
          if (widget.failed)
            Text(
              '無法載入進步曲線，請稍後再試。',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: SpiritColors.dangerText),
            )
          else if (progress == null)
            const LoadingState()
          else ...[
            _Chart(
              series: _series(progress),
              hidden: _hidden,
              toggleable: _mode == _ViewMode.subjects,
              onToggle: (name) => setState(() {
                _hidden.contains(name)
                    ? _hidden.remove(name)
                    : _hidden.add(name);
              }),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '熟練度 0–10',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<_Series> _series(GetApiAnalysisOverviewResponseProgress progress) {
    final cutoff = _isoDate(
      taipeiToday().subtract(Duration(days: _rangeDays - 1)),
    );
    List<DailyMastery> within(List<DailyMastery> data) =>
        // String comparison, which is exactly what the web does: an ISO
        // date sorts and compares as text, so this needs no parsing.
        data.where((day) => day.date.compareTo(cutoff) >= 0).toList();

    if (_mode == _ViewMode.overall) {
      return [_Series('整體', _seriesColors[0], within(progress.overall))];
    }
    return [
      for (final (index, subject) in progress.subjects.indexed)
        _Series(
          subject.subjectName,
          _seriesColors[(index + 1) % _seriesColors.length],
          within(subject.dailyStats),
        ),
    ];
  }
}

/// The curve itself.
///
/// `fl_chart` stands in for the web's recharts. Nulls are not plotted at
/// all, which is the same result as recharts' `connectNulls`: a day with no
/// practice leaves no point and the line runs straight across it.
class _Chart extends StatelessWidget {
  const _Chart({
    required this.series,
    required this.hidden,
    required this.toggleable,
    required this.onToggle,
  });

  final List<_Series> series;
  final Set<String> hidden;
  final bool toggleable;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final present = series.where((s) => s.data.isNotEmpty).toList();
    if (present.isEmpty) {
      return SizedBox(
        height: 160,
        child: Center(
          child: Text('尚無資料', style: Theme.of(context).textTheme.bodySmall),
        ),
      );
    }

    // One x axis for every series, so two subjects practised on different
    // days still line up. The index into this list is the x value, which is
    // what lets the labels stay readable without date maths in the painter.
    final dates = {
      for (final s in present) ...s.data.map((day) => day.date),
    }.toList()..sort();
    final xOf = {for (final (index, date) in dates.indexed) date: index};

    final shown = present
        .where((s) => !toggleable || !hidden.contains(s.name))
        .toList();

    return Column(
      children: [
        SizedBox(
          height: 220,
          child: LineChart(
            LineChartData(
              minY: 0,
              maxY: 10,
              minX: 0,
              maxX: (dates.length - 1).toDouble(),
              gridData: const FlGridData(
                drawVerticalLine: false,
                horizontalInterval: 2,
              ),
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: 2,
                    reservedSize: 28,
                    getTitlesWidget: (value, _) => Text(
                      value.toStringAsFixed(0),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 24,
                    // Five labels at most, whatever the range: 90 dates
                    // would overlap into a grey smear.
                    interval: (dates.length / 5).ceilToDouble().clamp(
                      1,
                      double.infinity,
                    ),
                    getTitlesWidget: (value, _) {
                      final index = value.round();
                      if (index < 0 || index >= dates.length) {
                        return const SizedBox.shrink();
                      }
                      return Text(
                        // `MM/DD`, as the web's `date.slice(5)` gives.
                        dates[index].substring(5),
                        style: Theme.of(context).textTheme.labelSmall,
                      );
                    },
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => SpiritColors.paper,
                  tooltipBorder: const BorderSide(color: SpiritColors.line),
                  getTooltipItems: (spots) => [
                    for (final spot in spots)
                      LineTooltipItem(
                        '${shown[spot.barIndex].name} '
                        '${spot.y.toStringAsFixed(2)}',
                        TextStyle(
                          fontSize: SpiritText.caption,
                          fontWeight: FontWeight.w600,
                          color: shown[spot.barIndex].color,
                        ),
                      ),
                  ],
                ),
              ),
              lineBarsData: [
                for (final s in shown)
                  LineChartBarData(
                    isCurved: true,
                    preventCurveOverShooting: true,
                    color: s.color,
                    barWidth: 2,
                    dotData: FlDotData(
                      getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                        radius: 2,
                        color: s.color,
                        strokeWidth: 0,
                      ),
                    ),
                    spots: [
                      for (final day in s.data)
                        if (xOf[day.date] != null)
                          FlSpot(
                            xOf[day.date]!.toDouble(),
                            day.weightedMastery,
                          ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        // The legend doubles as the series toggle in 各科 view, which is the
        // web's own arrangement: with seven lines, hiding six is how a
        // single subject gets read.
        Padding(
          padding: const EdgeInsets.only(top: SpiritSpace.x2),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: SpiritSpace.x3,
            runSpacing: SpiritSpace.x1,
            children: [
              for (final s in present)
                _LegendItem(
                  name: s.name,
                  color: s.color,
                  off: toggleable && hidden.contains(s.name),
                  onTap: toggleable ? () => onToggle(s.name) : null,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.name,
    required this.color,
    required this.off,
    required this.onTap,
  });

  final String name;
  final Color color;
  final bool off;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: off ? 0.3 : 1,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: SpiritSpace.x1,
          children: [
            Container(width: 16, height: 3, color: color),
            Text(name, style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    ),
  );
}

/// The small segmented control the three paid cards use.
class _TabGroup<T> extends StatelessWidget {
  const _TabGroup({
    required this.value,
    required this.onChanged,
    required this.options,
  });

  final T value;
  final ValueChanged<T> onChanged;
  final List<({T value, String label})> options;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: SpiritColors.mist,
        borderRadius: BorderRadius.circular(SpiritRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in options)
            GestureDetector(
              onTap: () => onChanged(option.value),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: SpiritSpace.x3,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: option.value == value
                      ? SpiritColors.paper
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(SpiritRadius.pill),
                ),
                child: Text(
                  option.label,
                  style: TextStyle(
                    fontSize: SpiritText.caption,
                    fontWeight: FontWeight.w600,
                    color: option.value == value
                        ? SpiritColors.forest
                        : SpiritColors.muted,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// 遺忘風險提示
// ---------------------------------------------------------------------------

/// A subject with the categories it is filed under.
///
/// Subject names are not unique -- two exams can each have a 數學 -- so the
/// bare name leaves two different rows looking identical. Several categories
/// are possible because `subject_category` is many-to-many, and none at all
/// is normal, in which case this is just the name.
String _subjectLabel(String subject, List<String> categories) =>
    categories.isEmpty ? subject : '$subject（${categories.join('、')}）';

/// Status colours, reserved for risk and never reused as a series hue.
///
/// Each ships with a glyph and a word, so the level never rests on colour
/// alone -- the bar beside them is the magnitude, not the identity.
const _riskMeta =
    <
      String,
      ({String label, String icon, Color text, Color background, Color bar})
    >{
      'high': (
        label: '高風險',
        icon: '▲',
        text: Color(0xFF963B28),
        background: Color(0xFFFBECE7),
        bar: Color(0xFFC0432C),
      ),
      'medium': (
        label: '中風險',
        icon: '◆',
        text: Color(0xFF7A5713),
        background: Color(0xFFFBF1DE),
        bar: Color(0xFFB3861F),
      ),
      'low': (
        label: '低風險',
        icon: '●',
        text: Color(0xFF2F6B4F),
        background: Color(0xFFE8F1EA),
        bar: Color(0xFF3F8C66),
      ),
    };

class _ForgettingRiskCard extends StatelessWidget {
  const _ForgettingRiskCard({required this.items, required this.failed});

  final List<ForgettingRiskItem>? items;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final list = items;
    final muted = Theme.of(context).textTheme.bodySmall;

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          const SectionHeading(title: '遺忘風險提示'),
          Text(
            '依預估記憶保留率排序，最可能忘記的排在最前面，建議由上往下複習。',
            style: muted?.copyWith(height: SpiritText.leadingRelaxed),
          ),
          if (failed)
            Text(
              '無法載入遺忘風險分析，請稍後再試。',
              style: muted?.copyWith(color: SpiritColors.dangerText),
            )
          else if (list == null)
            const LoadingState()
          else if (list.isEmpty)
            Text('還沒有足夠的練習紀錄。先做幾題，這裡就會列出需要複習的觀念。', style: muted)
          else
            for (final item in list) _RiskRow(item: item),
        ],
      ),
    );
  }
}

class _RiskRow extends StatelessWidget {
  const _RiskRow({required this.item});

  final ForgettingRiskItem item;

  @override
  Widget build(BuildContext context) {
    // An unknown level keeps the row rather than dropping it: the server
    // could add a fourth, and a concept missing from this list is the one
    // failure the card exists to prevent.
    final meta =
        _riskMeta[item.level] ??
        (
          label: item.level,
          icon: '●',
          text: SpiritColors.inkSoft,
          background: SpiritColors.mist,
          bar: SpiritColors.muted,
        );
    final retention = (item.retention * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x2,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x2,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.concept,
                    style: const TextStyle(
                      fontSize: SpiritText.small,
                      fontWeight: FontWeight.w700,
                      color: SpiritColors.ink,
                    ),
                  ),
                  Text(
                    _subjectLabel(item.subject, item.categories),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: meta.background,
                borderRadius: BorderRadius.circular(SpiritRadius.pill),
              ),
              child: Text(
                '${meta.icon} ${meta.label}',
                style: TextStyle(
                  fontSize: SpiritText.caption,
                  fontWeight: FontWeight.w700,
                  color: meta.text,
                ),
              ),
            ),
          ],
        ),
        Row(
          spacing: SpiritSpace.x3,
          children: [
            Expanded(
              child: SpiritProgress(
                value: retention,
                max: 100,
                fill: meta.bar,
                label: '預估記憶保留率 $retention%',
              ),
            ),
            Text(
              '$retention%',
              style: const TextStyle(
                fontSize: SpiritText.caption,
                fontWeight: FontWeight.w700,
                color: SpiritColors.ink,
              ),
            ),
          ],
        ),
        Text(
          '上次練習 ${item.daysSinceReview} 天前 · '
          '熟練度 ${item.mastery.toStringAsFixed(1)}',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 答題速度分析
// ---------------------------------------------------------------------------

/// A diverging pair: two poles with a neutral midpoint at the median.
///
/// Slower is the one that wants attention, so it takes the warm hue -- but
/// neither is labelled good or bad on its own, which is why accuracy sits
/// beside it.
const _speedSlower = Color(0xFFC2561F);
const _speedFaster = Color(0xFF2F6B4F);

int _toSeconds(int ms) => (ms / 1000).round();

class _SpeedCard extends StatelessWidget {
  const _SpeedCard({required this.items, required this.failed});

  final List<SpeedComparison>? items;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final list = items;
    final muted = Theme.of(context).textTheme.bodySmall;

    // One shared scale across rows, so bar lengths are comparable between
    // subjects rather than each row being self-normalised.
    final comparable = (list ?? const <SpeedComparison>[])
        .where((item) => item.deltaMs != null)
        .map((item) => item.deltaMs!.abs())
        .fold(1, (a, b) => a > b ? a : b);

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          const SectionHeading(title: '答題速度分析'),
          Text(
            '近 $_speedDays 天每題花費時間的中位數，與平台中位數比較。'
            '偏慢不一定是壞事，請一併看正確率。',
            style: muted?.copyWith(height: SpiritText.leadingRelaxed),
          ),
          if (failed)
            Text(
              '無法載入答題速度分析，請稍後再試。',
              style: muted?.copyWith(color: SpiritColors.dangerText),
            )
          else if (list == null)
            const LoadingState()
          else if (list.isEmpty)
            Text('近 $_speedDays 天還沒有計時的作答紀錄，練習幾題後這裡就會出現比較。', style: muted)
          else
            for (final item in list) _SpeedRow(item: item, scale: comparable),
        ],
      ),
    );
  }
}

class _SpeedRow extends StatelessWidget {
  const _SpeedRow({required this.item, required this.scale});

  final SpeedComparison item;

  /// The largest absolute delta on the card, so every bar shares one scale.
  final int scale;

  @override
  Widget build(BuildContext context) {
    final delta = item.deltaMs;
    final slower = delta != null && delta > 0;
    final color = delta == null
        ? SpiritColors.disabled
        : slower
        ? _speedSlower
        : _speedFaster;
    final label = _subjectLabel(item.subject, item.categories);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x2,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: SpiritText.small,
            fontWeight: FontWeight.w700,
            color: SpiritColors.ink,
          ),
        ),
        Text(
          '你 ${_toSeconds(item.userMedianMs)}s'
          '${item.platformMedianMs == null ? '' : ' · 中位數 ${_toSeconds(item.platformMedianMs!)}s'}'
          ' · 正確率 ${item.accuracy.round()}%'
          ' · ${formatNumber(item.sampleCount)} 題',
          style: Theme.of(context).textTheme.labelSmall,
        ),
        if (delta == null)
          // Never render a zero-length bar as if it meant 「equal to the
          // median」 -- the comparison simply is not available yet.
          Text('樣本還不足以與平台比較', style: Theme.of(context).textTheme.labelSmall)
        else ...[
          _DivergingBar(
            fraction: delta.abs() / scale,
            slower: slower,
            color: color,
            label:
                '$label：比平台中位數${slower ? '慢' : '快'} '
                '${_toSeconds(delta).abs()} 秒',
          ),
          Row(
            children: [
              Text('← 較快', style: Theme.of(context).textTheme.labelSmall),
              Expanded(
                child: Text(
                  slower
                      ? '慢 ${_toSeconds(delta)}s'
                      : '快 ${_toSeconds(delta).abs()}s',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: SpiritText.caption,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
              Text('較慢 →', style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ],
      ],
    );
  }
}

/// A bar growing out from a centre rule: left of it is faster, right slower.
class _DivergingBar extends StatelessWidget {
  const _DivergingBar({
    required this.fraction,
    required this.slower,
    required this.color,
    required this.label,
  });

  final double fraction;
  final bool slower;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: label,
    child: SizedBox(
      height: 20,
      child: Stack(
        children: [
          Positioned(
            top: 6,
            left: 0,
            right: 0,
            child: Container(
              height: 8,
              decoration: BoxDecoration(
                color: SpiritColors.mist,
                borderRadius: BorderRadius.circular(SpiritRadius.pill),
              ),
            ),
          ),
          Align(
            alignment: Alignment.center,
            child: Container(width: 1, color: const Color(0xFFC9C3BB)),
          ),
          // Half the width is one pole, so a bar can never cross the
          // centre; 2px of clearance keeps the two sides from touching,
          // and only the outer, data-carrying end is rounded.
          // The slower pole is the right half of the track and the faster
          // pole the left, so the outer box picks the half and the inner
          // alignment pins the bar's root to the centre rule.
          Align(
            alignment: slower ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              child: Align(
                alignment: slower
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: fraction.clamp(0.0, 1.0),
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: slower ? 2 : 0,
                      right: slower ? 0 : 2,
                    ),
                    child: Container(
                      height: 10,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.horizontal(
                          left: Radius.circular(slower ? 0 : 2),
                          right: Radius.circular(slower ? 2 : 0),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
