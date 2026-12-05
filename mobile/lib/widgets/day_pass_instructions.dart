import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../api/generated/models.dart';
import '../core/number_format.dart';
import '../core/subscription.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import 'ui.dart';

/// What to pay, and where -- `webapp/components/DayPassInstructions.tsx`.
///
/// This is the whole reason the ATM and convenience-store methods can be
/// offered at all: ECPay issues a number and the money arrives whenever the
/// person gets round to paying it, so the number has to survive the screen
/// that first showed it. It is rendered from our own API rather than from
/// anything ECPay hands back, which also means it works days later and on
/// another device -- including the web, which shows the same panel from the
/// same row.
class DayPassInstructions extends StatelessWidget {
  const DayPassInstructions({
    super.key,
    required this.purchase,
    this.showActions = true,
  });

  final DayPassPurchase purchase;

  /// False where this panel is not the whole screen -- on the profile
  /// screen it sits under the subscription card, where a 個人資料頁 button
  /// would lead to the screen it is already on.
  final bool showActions;

  @override
  Widget build(BuildContext context) {
    final plan = getSubscriptionPlan(purchase.plan);
    final deadline = purchase.expireAt == null
        ? null
        : formatTaiwanDateTime(purchase.expireAt);
    final description = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed);

    return SpiritPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x3,
        children: [
          Semantics(
            liveRegion: true,
            child: Row(
              spacing: SpiritSpace.x2,
              children: [
                const Icon(
                  Icons.schedule,
                  size: SpiritSizes.iconMd,
                  color: SpiritColors.goldInk,
                ),
                Expanded(
                  child: Text(
                    '已取得繳費資訊，尚未完成付款。',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
          ),
          Text(
            // The days are stated because they are what was bought, and
            // because they start counting from payment rather than now.
            '${plan?.name ?? purchase.plan} · '
            'NT\$${formatNumber(purchase.amount)}'
            '（繳費完成後開通 ${purchase.days} 天）',
            style: const TextStyle(
              fontSize: SpiritText.small,
              fontWeight: FontWeight.w600,
              color: SpiritColors.ink,
            ),
          ),

          if (purchase.choosePayment == 'ATM' && purchase.vAccount != null) ...[
            _CopyableNumber(label: '銀行代碼', value: purchase.bankCode ?? ''),
            _CopyableNumber(label: '虛擬帳號', value: purchase.vAccount!),
            Text(
              '可用網路銀行或實體 ATM 轉帳。這組帳號只對這一筆付款有效，金額必須完全相同。',
              style: description,
            ),
          ],

          if (purchase.choosePayment == 'CVS' &&
              purchase.paymentNo != null) ...[
            _CopyableNumber(label: '繳費代碼', value: purchase.paymentNo!),
            Text('到 7-ELEVEN、全家、萊爾富或 OK 的櫃台出示代碼繳費。', style: description),
          ],

          if (purchase.choosePayment == 'BARCODE' &&
              purchase.barcode1 != null) ...[
            _CopyableNumber(label: '條碼一', value: purchase.barcode1!),
            _CopyableNumber(label: '條碼二', value: purchase.barcode2 ?? ''),
            _CopyableNumber(label: '條碼三', value: purchase.barcode3 ?? ''),
            // ECPay returns the digits only, not a barcode image, and
            // turning them into a scannable Code39 is the client's job --
            // not done here, so the store keys them in instead.
            Text('到超商櫃台請店員以這三段號碼繳費。', style: description),
          ],

          if (deadline != null)
            NoticeBox(
              tone: NoticeTone.warning,
              icon: Icons.warning_amber_rounded,
              child: Text(
                '請在 $deadline 前完成繳費，逾期這組號碼就會失效，需要重新購買。',
                style: const TextStyle(
                  fontSize: SpiritText.small,
                  height: SpiritText.leadingRelaxed,
                  color: SpiritColors.goldInk,
                ),
              ),
            ),

          Text(
            showActions
                ? '繳費後開通需要幾分鐘到幾小時，不需要再回到這個頁面。'
                      '這組號碼隨時可以在個人資料頁再次查看。'
                : '繳費後開通需要幾分鐘到幾小時。',
            style: description,
          ),

          if (showActions)
            Row(
              spacing: SpiritSpace.x3,
              children: [
                Expanded(
                  child: SpiritButton(
                    label: '個人資料頁',
                    onPressed: () => context.go(Routes.user),
                  ),
                ),
                Expanded(
                  child: SpiritButton(
                    label: '先去練習',
                    variant: SpiritButtonVariant.secondary,
                    onPressed: () => context.go(Routes.adaptive),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A number the user has to retype into an ATM or read to a clerk.
class _CopyableNumber extends StatefulWidget {
  const _CopyableNumber({required this.label, required this.value});

  final String label;
  final String value;

  @override
  State<_CopyableNumber> createState() => _CopyableNumberState();
}

class _CopyableNumberState extends State<_CopyableNumber> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.value));
    if (!mounted) return;
    setState(() => _copied = true);
    // Back to 複製 after a moment, the way the web's two-second timeout
    // does. Checked for `mounted` again: the panel can be replaced by the
    // paid state while this is pending.
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: SpiritSpace.x3,
      vertical: SpiritSpace.x3,
    ),
    decoration: BoxDecoration(
      color: SpiritColors.cream,
      borderRadius: BorderRadius.circular(SpiritRadius.control),
      border: Border.all(color: SpiritColors.line),
    ),
    child: Row(
      spacing: SpiritSpace.x3,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(widget.label, style: Theme.of(context).textTheme.labelSmall),
              // Selectable as well as copyable: at an ATM the number is
              // read off the glass more often than pasted, and a long
              // press that does nothing reads as a broken field.
              SelectableText(
                widget.value,
                style: const TextStyle(
                  fontSize: SpiritText.subtitle,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                  color: SpiritColors.ink,
                ),
              ),
            ],
          ),
        ),
        SpiritButton(
          label: _copied ? '已複製' : '複製',
          icon: _copied ? Icons.check : Icons.copy,
          variant: SpiritButtonVariant.quiet,
          size: SpiritButtonSize.sm,
          onPressed: widget.value.isEmpty ? null : _copy,
        ),
      ],
    ),
  );
}
