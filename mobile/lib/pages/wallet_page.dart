import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/generated/models.dart';
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../core/number_format.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/ui.dart';

/// 積分紀錄 -- `webapp/app/user/wallet/WalletClient.tsx`.
///
/// Every movement of points, newest first, each row showing the balance it
/// left behind. The balance after is what makes the list auditable: a reader
/// who disagrees with their total can find the row where the two parted.
class WalletPage extends StatefulWidget {
  const WalletPage({super.key});

  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage> {
  GetApiWalletResponse? _wallet;
  int _page = 1;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int targetPage) async {
    final api = context.read<AuthController>().api;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await api.getApiWallet(query: pageQuery(targetPage));
      if (!mounted) return;
      setState(() {
        _wallet = data;
        _page = targetPage;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '無法載入積分紀錄，請確認已登入。');
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AppShell(
    onRefresh: () => _load(_page),
    child: AuthGuard(child: PageBody(child: _body())),
  );

  Widget _body() {
    final wallet = _wallet;
    if (_loading && wallet == null) return const LoadingState();

    final error = _error;
    if (error != null && wallet == null) {
      return ErrorStateView(message: error, onRetry: () => _load(_page));
    }

    if (wallet == null || wallet.data.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x6,
        children: [
          const _Heading(),
          EmptyStateView(
            message: '尚無積分紀錄',
            icon: Icons.savings_outlined,
            action: SpiritButton(
              label: '開始智慧練習',
              onPressed: () => context.go(Routes.adaptive),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        const _Heading(),
        for (final item in wallet.data) _TransactionRow(item: item),
        SpiritPager(
          page: _page,
          totalPages: wallet.paginate.totalPages,
          busy: _busy,
          onChange: _load,
        ),
        if (error != null)
          ErrorStateView(message: error, onRetry: () => _load(_page)),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading();

  @override
  Widget build(BuildContext context) =>
      const PageHeading(title: '積分紀錄', subtitle: '查看每一筆積分的獲得明細。');
}

class _TransactionRow extends StatelessWidget {
  const _TransactionRow({required this.item});

  final PointTransaction item;

  /// Every type the backend currently writes.
  ///
  /// The column is deliberately open-ended (see
  /// `db/table/point_transaction.sql`), so an unknown code is **printed as
  /// itself** rather than hidden: a movement the user can see in their
  /// balance but not in this list is the one failure this screen must not
  /// have.
  static const Map<String, String> _typeLabel = {
    'EARN_REPLY': '答題獲得',
    'SPEND_EGG_REDEEM': '兌換精靈蛋',
    'SPEND_GUARDIAN_INVEST': '投入培育',
    'ADMIN_ADJUST': '手動調整',
  };

  @override
  Widget build(BuildContext context) {
    final positive = item.amount >= 0;
    return SpiritCard(
      padding: const EdgeInsets.symmetric(
        horizontal: SpiritSpace.x4,
        vertical: SpiritSpace.x3,
      ),
      radius: SpiritRadius.control,
      child: Row(
        spacing: SpiritSpace.x3,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(
              color: SpiritColors.goldSoft,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.monetization_on_outlined,
              size: SpiritSizes.iconMd,
              color: SpiritColors.goldInk,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  _typeLabel[item.type] ?? item.type,
                  style: const TextStyle(
                    fontSize: SpiritText.small,
                    fontWeight: FontWeight.w600,
                    color: SpiritColors.ink,
                  ),
                ),
                // Minute precision, not the web's seconds: every other
                // timestamp in this app is `formatTaiwanDateTime`, and one
                // screen printing seconds reads as a different product
                // rather than as more detail. A batch of replies filed in
                // the same second is told apart by its amount, not by its
                // clock.
                Text(
                  formatTaiwanDateTime(item.createdAt),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 2,
            children: [
              Text(
                formatSignedNumber(item.amount),
                style: TextStyle(
                  fontSize: SpiritText.body,
                  fontWeight: FontWeight.w700,
                  color: positive
                      ? SpiritColors.successText
                      : SpiritColors.dangerText,
                ),
              ),
              Text(
                '餘額 ${formatNumber(item.balanceAfter)}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
