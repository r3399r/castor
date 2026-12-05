import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/generated/models.dart';
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../core/number_format.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/ui.dart';

/// 公益捐款紀錄 -- `webapp/app/impact/ImpactClient.tsx`.
///
/// **Deliberately outside `AuthGuard`.** Needing no sign-in is the whole
/// point: a record only account holders can read is not evidence. Both
/// requests go out unauthenticated, which is also what the CloudFront
/// behavior in front of `/api/info/*` allows -- it does not forward
/// `Authorization`, so sending a token here would be stripped anyway.
///
/// The screen's only job is to be checkable, so each batch prints the three
/// numbers that make up the transfer -- count × unit amount, plus the
/// operator's top-up, equals what left the bank account -- next to the
/// evidence for that figure. A total with no breakdown would be a claim.
class ImpactPage extends StatefulWidget {
  const ImpactPage({super.key});

  @override
  State<ImpactPage> createState() => _ImpactPageState();
}

class _ImpactPageState extends State<ImpactPage> {
  GetApiInfoDonationResponse? _data;
  int _page = 1;
  bool _loading = true;
  bool _busy = false;
  bool _error = false;

  // The roster has its own request and its own failure, deliberately not
  // folded into the one above: it is unpaginated, never changes with the
  // page, and the payout record is what this screen is for -- losing the
  // roster must not take the records down with it.
  List<CharityRosterOrganization>? _roster;
  bool _rosterError = false;

  @override
  void initState() {
    super.initState();
    _load(1);
    _loadRoster();
  }

  Future<void> _load(int targetPage) async {
    final api = context.read<AuthController>().api;
    setState(() {
      _busy = true;
      _error = false;
    });
    try {
      final res = await api.getApiInfoDonation(query: pageQuery(targetPage));
      if (!mounted) return;
      setState(() {
        _data = res;
        _page = targetPage;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = true);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _busy = false;
        });
      }
    }
  }

  Future<void> _loadRoster() async {
    final api = context.read<AuthController>().api;
    try {
      final res = await api.getApiInfoCharityOrganization();
      if (mounted) setState(() => _roster = res);
    } catch (_) {
      if (mounted) setState(() => _rosterError = true);
    }
  }

  Future<void> _refresh() async {
    await Future.wait([_load(_page), _loadRoster()]);
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;

    if (_loading && data == null) {
      return const AppShell(child: PageBody(child: LoadingState()));
    }
    if (data == null) {
      return AppShell(
        onRefresh: _refresh,
        child: PageBody(
          child: ErrorStateView(
            message: '暫時無法載入公益捐款紀錄，請稍後再試。',
            onRetry: () => _load(_page),
          ),
        ),
      );
    }

    return AppShell(
      onRefresh: _refresh,
      child: PageBody(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: SpiritSpace.x6,
          children: [
            const _Heading(),
            _Summary(summary: data.summary),
            if (data.data.isEmpty)
              const EmptyStateView(
                message:
                    '還沒有已公開的撥款紀錄。'
                    '營運者會定期彙整撥款，完成並取得證明後公布於此。',
                icon: Icons.inbox_outlined,
              )
            else
              for (final batch in data.data) _BatchCard(batch: batch),
            // Shown even while a page is in flight: the row is how the
            // reader knows which page they asked for, so hiding it on
            // every tap would make the list jump.
            SpiritPager(
              page: _page,
              totalPages: data.paginate.totalPages,
              busy: _busy,
              onChange: _load,
            ),
            if (_error)
              ErrorStateView(
                message: '這一頁沒有載入成功，請再試一次。',
                onRetry: () => _load(_page),
              ),
            _Roster(
              roster: _roster,
              failed: _rosterError,
              onRetry: () {
                setState(() => _rosterError = false);
                _loadRoster();
              },
            ),
            const _AboutPanel(),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x2,
    children: [
      Text(
        'Learn for Good',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: SpiritColors.leaf,
          letterSpacing: 1.2,
        ),
      ),
      Text('公益捐款紀錄', style: Theme.of(context).textTheme.headlineSmall),
      Text(
        '使用者把精靈養到 LV5，就能指定一個公益組織，'
        '由平台營運者個人捐出款項——使用者不需付費。'
        '這一頁列出所有已完成的撥款，連同匯款證明，任何人都可以核對。',
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
      ),
    ],
  );
}

/// The running totals, and the sentence that says how the promised figure is
/// built.
///
/// That sentence is not decoration: the two halves are priced differently --
/// what is already chosen uses the amount frozen at that moment, and only
/// the unchosen half is valued at today's rate -- so the total cannot be
/// re-derived from the rate alone.
class _Summary extends StatelessWidget {
  const _Summary({required this.summary});

  final DonationRecordSummary summary;

  @override
  Widget build(BuildContext context) => SpiritPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x4,
      children: [
        const SectionHeading(title: '累計'),
        _Figures([
          ('已完成撥款', 'NT\$${formatNumber(summary.transferredAmount)}'),
          ('撥款批次', '${formatNumber(summary.publishedBatchCount)} 批'),
          (
            '已指定',
            '${formatNumber(summary.confirmedCount)} 筆 · '
                'NT\$${formatNumber(summary.confirmedAmount)}',
          ),
          (
            '尚未指定',
            '${formatNumber(summary.pendingCount)} 筆 · '
                'NT\$${formatNumber(summary.pendingAmount)}',
          ),
          ('累計應捐金額', 'NT\$${formatNumber(summary.promisedAmount)}'),
        ]),
        Text(
          '累計應捐金額＝已指定的金額 ＋ 尚未指定的筆數 × '
          '目前每筆 NT\$${formatNumber(summary.donationAmount)}。'
          '目前共有 ${formatNumber(summary.maxedGuardianCount)} 隻精靈達到 LV5。',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
        ),
      ],
    ),
  );
}

/// A `<dl>`: a label over its figure, wrapping rather than scrolling.
class _Figures extends StatelessWidget {
  const _Figures(this.entries);

  final List<(String, String)> entries;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: SpiritSpace.x6,
    runSpacing: SpiritSpace.x4,
    children: [
      for (final (label, value) in entries)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelSmall),
            Text(
              value,
              style: const TextStyle(
                fontSize: SpiritText.body,
                fontWeight: FontWeight.w700,
                color: SpiritColors.ink,
              ),
            ),
          ],
        ),
    ],
  );
}

class _BatchCard extends StatelessWidget {
  const _BatchCard({required this.batch});

  final DonationRecordBatch batch;

  @override
  Widget build(BuildContext context) {
    final organization = batch.organization;
    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x4,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpiritSpace.x1,
            children: [
              _OrganizationName(
                name: organization.name,
                websiteUrl: organization.websiteUrl,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                organization.introduction,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  height: SpiritText.leadingRelaxed,
                ),
              ),
            ],
          ),
          _Rows([
            ('匯款日期', _PlainValue(formatTaiwanDate(batch.transferredAt))),
            (
              '使用者指定筆數',
              // `donationUnitAmount` is null when the batch's donations
              // were not all the same amount, and the backend decides that
              // with a COUNT DISTINCT. When it is null the "57 × NT$100"
              // line is not true, so only the subtotal is shown.
              _PlainValue(
                batch.donationUnitAmount == null
                    ? '${formatNumber(batch.donationCount)} 筆 · '
                          '小計 NT\$${formatNumber(batch.donationSubtotal)}'
                    : '${formatNumber(batch.donationCount)} 筆 × '
                          'NT\$${formatNumber(batch.donationUnitAmount!)} = '
                          'NT\$${formatNumber(batch.donationSubtotal)}',
              ),
            ),
            ('營運者加碼', _PlainValue('NT\$${formatNumber(batch.platformTopUp)}')),
            (
              '實際匯出金額',
              _PlainValue(
                'NT\$${formatNumber(batch.transferredAmount)}',
                strong: true,
              ),
            ),
            if (batch.reference != null)
              ('交易序號', _PlainValue(batch.reference!)),
            ('證明文件', _Evidence(evidence: batch.evidence)),
          ]),
        ],
      ),
    );
  }
}

/// The organisation's name, linked to its own site when it has one.
class _OrganizationName extends StatelessWidget {
  const _OrganizationName({
    required this.name,
    required this.websiteUrl,
    this.style,
  });

  final String name;
  final String? websiteUrl;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final url = websiteUrl;
    if (url == null) return Text(name, style: style);
    return InkWell(
      onTap: () =>
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: SpiritSpace.x1,
        children: [
          Flexible(
            child: Text(name, style: style?.copyWith(color: SpiritColors.teal)),
          ),
          const Icon(
            Icons.open_in_new,
            size: SpiritSizes.iconSm,
            color: SpiritColors.teal,
          ),
        ],
      ),
    );
  }
}

/// A `<dl>` of label-over-value rows, stacked for a phone's width.
class _Rows extends StatelessWidget {
  const _Rows(this.rows);

  final List<(String, Widget)> rows;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x3,
    children: [
      for (final (label, value) in rows)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelSmall),
            value,
          ],
        ),
    ],
  );
}

class _PlainValue extends StatelessWidget {
  const _PlainValue(this.text, {this.strong = false});

  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: SpiritText.small,
      fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
      color: SpiritColors.ink,
    ),
  );
}

class _Evidence extends StatelessWidget {
  const _Evidence({required this.evidence});

  final List<DonationEvidence> evidence;

  /// The kinds the backend stores, in the reader's words.
  static const Map<String, String> _labels = {
    'TRANSFER_RECEIPT': '匯款證明',
    'ORG_RECEIPT': '受贈單位收據',
    'THANK_YOU_LETTER': '感謝狀',
  };

  @override
  Widget build(BuildContext context) {
    if (evidence.isEmpty) {
      // Should not happen: publishing refuses a batch with no evidence.
      // Saying so is better than an empty cell if it ever does.
      return Text('證明文件整理中', style: Theme.of(context).textTheme.bodySmall);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x1,
      children: [
        for (final item in evidence)
          InkWell(
            onTap: () => launchUrl(
              Uri.parse(item.url),
              mode: LaunchMode.externalApplication,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: SpiritSpace.x1,
                children: [
                  const Icon(
                    Icons.description_outlined,
                    size: SpiritSizes.iconSm,
                    color: SpiritColors.teal,
                  ),
                  Flexible(
                    child: Text(
                      item.caption ?? _labels[item.kind] ?? item.kind,
                      style: const TextStyle(
                        fontSize: SpiritText.small,
                        fontWeight: FontWeight.w600,
                        color: SpiritColors.teal,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.open_in_new,
                    size: SpiritSizes.iconXs,
                    color: SpiritColors.teal,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Who the money can go to, beside the record of where it went.
///
/// The payout list cannot answer this on its own: an organisation nobody has
/// chosen yet has no batch, so it appears nowhere above while being exactly
/// what a reader checking this page -- or a user about to reach LV5 -- wants
/// to see.
class _Roster extends StatelessWidget {
  const _Roster({
    required this.roster,
    required this.failed,
    required this.onRetry,
  });

  final List<CharityRosterOrganization>? roster;
  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final list = roster;
    final description = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed);

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x4,
        children: [
          const SectionHeading(title: '公益組織清單'),
          Text(
            '使用者把精靈養到 LV5 時，就是從這份清單裡指定一個單位。'
            '每個單位的「累計收到」只計已公開的撥款，'
            '所以全部加起來就等於上面的「已完成撥款」。',
            style: description,
          ),
          // Said out loud, because a screen that lists organisations beside
          // a platform's name implies a relationship that does not exist.
          // There is no agreement, sponsorship or partnership with any of
          // them: the operator donates the way any other donor does, and
          // the organisations have not endorsed anything.
          Text(
            '平台營運者與這些單位沒有合作、贊助或任何協議關係——'
            '就只是以個人捐款人的身分捐出款項，清單由營運者自行挑選，'
            '並不代表這些單位與本站有關聯或為本站背書。',
            style: description,
          ),
          if (failed)
            ErrorStateView(message: '暫時無法載入公益組織清單，請稍後再試。', onRetry: onRetry)
          else if (list == null)
            const LoadingState()
          else if (list.isEmpty)
            const EmptyStateView(message: '公益組織清單整理中。')
          else ...[
            Text(
              '共 ${formatNumber(list.where((o) => o.isActive).length)} 個單位可供指定',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            for (final organization in list)
              _RosterCard(organization: organization),
          ],
        ],
      ),
    );
  }
}

/// One organisation on the roster.
///
/// The amount is printed even when it is zero, and says so in words: a card
/// with nothing under it reads as a loading failure, while 尚未有撥款 is the
/// honest and common state -- an organisation enters the roster the moment it
/// is on offer, not when someone picks it.
class _RosterCard extends StatelessWidget {
  const _RosterCard({required this.organization});

  final CharityRosterOrganization organization;

  @override
  Widget build(BuildContext context) => SpiritCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpiritSpace.x2,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x2,
          children: [
            Expanded(
              child: _OrganizationName(
                name: organization.name,
                websiteUrl: organization.websiteUrl,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            // A withdrawn organisation is on this list only because it has
            // already been paid: its batches are still on the screen
            // above, so it has to stay nameable here. Saying why beats a
            // card that looks like it is still on offer.
            if (!organization.isActive) const SpiritBadge('已退出，不再接受指定'),
          ],
        ),
        if (organization.categories.isNotEmpty)
          Wrap(
            spacing: SpiritSpace.x1,
            runSpacing: SpiritSpace.x1,
            children: [
              for (final category in organization.categories)
                SpiritChip(category.name, tone: ChipTone.concept),
            ],
          ),
        Text(
          organization.introduction,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
        ),
        Text(
          organization.receivedAmount == 0
              ? '尚未有撥款'
              : '累計收到 NT\$${formatNumber(organization.receivedAmount)}．'
                    '${formatNumber(organization.batchCount)} 批',
          style: const TextStyle(
            fontSize: SpiritText.small,
            fontWeight: FontWeight.w700,
            color: SpiritColors.goldInk,
          ),
        ),
      ],
    ),
  );
}

class _AboutPanel extends StatelessWidget {
  const _AboutPanel();

  @override
  Widget build(BuildContext context) => SpiritPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x3,
      children: [
        const SectionHeading(title: '關於這些捐款'),
        Text(
          '款項全數由平台營運者以個人名義捐出，使用者在培育精靈的過程中不需付費，'
          '也不會向使用者募集任何財物。因此這些捐款不屬於使用者的捐贈行為，'
          '不會提供捐款收據或稅務抵扣憑證給使用者。'
          '每一筆撥款的受贈單位、金額與證明文件都列在這一頁，金額以實際匯出為準。',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
        ),
      ],
    ),
  );
}
