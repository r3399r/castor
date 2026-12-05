import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/api_error.dart';
import '../api/generated/models.dart' hide User;
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../core/beta.dart';
import '../core/number_format.dart';
import '../core/subscription.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/day_pass_instructions.dart';
import '../widgets/ui.dart';

/// 個人資料 -- `webapp/app/user/UserClient.tsx` and `SubscriptionCard.tsx`.
///
/// Three cards: who you are, what you are paying for, and how many points
/// you have earned. The subscription card is the substantial one and is
/// below, with the web's reasoning kept intact -- every state it
/// distinguishes is a wrong sentence that was once on screen.
///
/// **The profile row is read from the controller, not from `GET /user/me`.**
/// `POST /user/sync` already returned it at sign-in and the header shows the
/// same name and initial, so a second source here would let the two drift
/// apart within one screen. Saving a new name therefore ends with
/// `refreshMe()` rather than with a local assignment: the header has to move
/// too.
class UserPage extends StatelessWidget {
  const UserPage({super.key});

  @override
  Widget build(BuildContext context) => AppShell(
    onRefresh: () => context.read<AuthController>().refreshMe(),
    child: const AuthGuard(child: PageBody(child: _UserBody())),
  );
}

class _UserBody extends StatelessWidget {
  const _UserBody();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final me = auth.me;

    if (me == null) {
      return ErrorStateView(
        message: '無法載入使用者資料，請確認已登入。',
        onRetry: auth.refreshMe,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        const PageHeading(title: '個人資料'),
        _ProfileCard(me: me),
        const _SubscriptionCard(),
        _PointsCard(lifetimePoints: me.lifetimePoints),
      ],
    );
  }
}

class _ProfileCard extends StatefulWidget {
  const _ProfileCard({required this.me});

  final PostApiUserSyncResponse me;

  @override
  State<_ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends State<_ProfileCard> {
  final _controller = TextEditingController();
  bool _editing = false;
  bool _saving = false;
  String? _saveError;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _startEditing() {
    _controller.text = widget.me.name ?? '';
    setState(() {
      _editing = true;
      _saveError = null;
    });
  }

  Future<void> _save() async {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) return;
    final auth = context.read<AuthController>();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await auth.api.putApiUserMe(body: userNameBody(trimmed));
      // The PUT answers with the updated row, and it is deliberately
      // discarded: the header reads the controller's copy, so the only way
      // both move together is to let the controller re-read it.
      await auth.refreshMe();
      if (mounted) setState(() => _editing = false);
    } on ApiError catch (error) {
      if (mounted) {
        setState(
          () => _saveError = switch (error.status) {
            400 => '這個名稱無法使用，請換一個。',
            _ => '更新失敗，請稍後再試。',
          },
        );
      }
    } catch (_) {
      if (mounted) setState(() => _saveError = '更新失敗，請稍後再試。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.read<AuthController>();
    final me = widget.me;

    return SpiritCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpiritSpace.x4,
        children: [
          Row(
            spacing: SpiritSpace.x4,
            children: [
              _Avatar(avatar: me.avatar, name: me.name, email: me.email),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: SpiritSpace.x1,
                  children: [
                    if (_editing)
                      _NameField(
                        controller: _controller,
                        saving: _saving,
                        onSave: _save,
                        onCancel: () => setState(() => _editing = false),
                      )
                    else
                      Row(
                        spacing: SpiritSpace.x2,
                        children: [
                          Flexible(
                            child: Text(
                              (me.name?.isNotEmpty ?? false)
                                  ? me.name!
                                  : '未設定名稱',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          SpiritButton(
                            label: '編輯',
                            variant: SpiritButtonVariant.ghost,
                            size: SpiritButtonSize.sm,
                            onPressed: _startEditing,
                          ),
                        ],
                      ),
                    Text(
                      me.email ?? '',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_saveError != null)
            Text(
              _saveError!,
              style: const TextStyle(
                fontSize: SpiritText.small,
                color: SpiritColors.dangerText,
              ),
            ),
          SpiritButton(
            label: '登出',
            variant: SpiritButtonVariant.secondary,
            onPressed: auth.logout,
          ),
        ],
      ),
    );
  }
}

class _NameField extends StatelessWidget {
  const _NameField({
    required this.controller,
    required this.saving,
    required this.onSave,
    required this.onCancel,
  });

  final TextEditingController controller;
  final bool saving;
  final Future<void> Function() onSave;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: SpiritSpace.x2,
    children: [
      TextField(
        controller: controller,
        autofocus: true,
        enabled: !saving,
        // 255 is the column's width in `db/table/user.sql`. Enforced here
        // as well as there so a long name is refused while it is being
        // typed rather than by a 400 after a round trip.
        maxLength: 255,
        maxLengthEnforcement: MaxLengthEnforcement.enforced,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => onSave(),
        decoration: const InputDecoration(labelText: '顯示名稱', counterText: ''),
      ),
      Row(
        spacing: SpiritSpace.x2,
        children: [
          Expanded(
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) => SpiritButton(
                label: '儲存',
                loadingLabel: '儲存中…',
                loading: saving,
                onPressed: value.text.trim().isEmpty ? null : onSave,
              ),
            ),
          ),
          SpiritButton(
            label: '取消',
            variant: SpiritButtonVariant.quiet,
            onPressed: saving ? null : onCancel,
          ),
        ],
      ),
    ],
  );
}

/// The Google avatar, or the first character of the name.
class _Avatar extends StatelessWidget {
  const _Avatar({
    required this.avatar,
    required this.name,
    required this.email,
  });

  final String? avatar;
  final String? name;
  final String? email;

  static const double _size = 64;

  @override
  Widget build(BuildContext context) {
    final url = avatar;
    final initial =
        ((name?.isNotEmpty ?? false)
                ? name!
                : (email?.isNotEmpty ?? false)
                ? email!
                : '?')
            .runes
            .first;

    final fallback = Container(
      width: _size,
      height: _size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: SpiritColors.mist,
        shape: BoxShape.circle,
      ),
      child: Text(
        String.fromCharCode(initial).toUpperCase(),
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: SpiritColors.forest,
        ),
      ),
    );

    if (url == null || url.isEmpty) return fallback;
    return ClipOval(
      child: Image.network(
        url,
        width: _size,
        height: _size,
        fit: BoxFit.cover,
        // Google's avatar host answers without a referer, and a stale or
        // revoked URL is common enough -- the photo changes and the old one
        // 404s -- that the initial has to be the fallback rather than a
        // broken-image glyph.
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _PointsCard extends StatelessWidget {
  const _PointsCard({required this.lifetimePoints});

  final int lifetimePoints;

  @override
  Widget build(BuildContext context) => SpiritCard(
    child: Row(
      spacing: SpiritSpace.x4,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: const BoxDecoration(
            color: SpiritColors.goldSoft,
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.monetization_on_outlined,
            size: SpiritSizes.iconLg,
            color: SpiritColors.goldInk,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text('累積積分', style: Theme.of(context).textTheme.labelSmall),
              Text(
                formatNumber(lifetimePoints),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ],
          ),
        ),
        SpiritButton(
          label: '查看紀錄',
          variant: SpiritButtonVariant.secondary,
          size: SpiritButtonSize.sm,
          onPressed: () => context.go(Routes.wallet),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// 訂閱狀態
// ---------------------------------------------------------------------------

/// What the user is paying for, and the one button that stops it.
///
/// Ported from `webapp/app/user/SubscriptionCard.tsx`. One rule governs
/// every state below: **only `active` may mention a future charge**, because
/// only `active` means an agreement exists at the provider. Everything else
/// has already been paid for in full.
class _SubscriptionCard extends StatefulWidget {
  const _SubscriptionCard();

  @override
  State<_SubscriptionCard> createState() => _SubscriptionCardState();
}

class _SubscriptionCardState extends State<_SubscriptionCard> {
  SubscriptionView? _view;
  Map<String, int>? _amounts;
  DayPassPurchase? _unpaid;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    _loadAmounts();
    _loadUnpaid();
  }

  Future<void> _load() async {
    final api = context.read<AuthController>().api;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Two requests, one state: the current period says what is in force
      // and the history says what came before it, and `deriveSubscriptionView`
      // needs both to tell "never paid" from "paid once, expired".
      final results = await Future.wait([
        api.getApiSubscriptionMe(),
        api.getApiSubscriptionHistory(),
      ]);
      if (!mounted) return;
      setState(() {
        _view = deriveSubscriptionView(
          results[0] as SubscriptionStatus,
          results[1] as List<SubscriptionHistoryItem>,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '無法載入訂閱資料，請稍後再試。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadAmounts() async {
    final api = context.read<AuthController>().api;
    try {
      final plans = await api.getApiInfoPlans();
      if (mounted) setState(() => _amounts = planAmounts(plans));
    } catch (_) {
      // No price rather than a wrong one. The card still names the plan,
      // which is the part a reader is checking here.
    }
  }

  /// Separate from [_load], and silent on failure: the subscription state is
  /// the point of this card, and a failed read of the purchase list must not
  /// replace it with an error. The payment result screen promises these
  /// numbers can be found here again -- this is what keeps that promise.
  Future<void> _loadUnpaid() async {
    final api = context.read<AuthController>().api;
    try {
      final purchases = await api.getApiPaymentPurchases();
      if (mounted) setState(() => _unpaid = _findUnpaidPass(purchases.data));
    } catch (_) {
      if (mounted) setState(() => _unpaid = null);
    }
  }

  /// A day pass whose code has been issued and not paid.
  ///
  /// Independent of the subscription state: an unpaid ATM order can sit
  /// beside any of them, including a free account that has never paid for
  /// anything. `created` is skipped because there is no number to show until
  /// ECPay sends one.
  static DayPassPurchase? _findUnpaidPass(List<DayPassPurchase> purchases) {
    for (final purchase in purchases) {
      if (purchase.choosePayment != 'Credit' && purchase.status == 'awaiting') {
        return purchase;
      }
    }
    return null;
  }

  /// Turns auto-renew off.
  ///
  /// Access is not revoked -- the period already paid for runs to its end --
  /// but it cannot be undone at the provider, so resubscribing later is a
  /// fresh agreement charged on the spot.
  ///
  /// Offered only in the `active` state, the only one where an agreement
  /// exists. It used to be offered whenever the user had access, so a
  /// day-pass buyer could "cancel" a one-off purchase: the request
  /// succeeded, nothing was stopped, and the card then claimed the pass had
  /// been cancelled.
  Future<void> _cancel() async {
    final auth = context.read<AuthController>();
    try {
      await auth.api.postApiSubscriptionCancel(body: emptyBody);
    } catch (_) {
      return Future.error('取消失敗，請稍後再試。若狀況持續，請與我們聯絡。');
    }
    // The cancel and the reload are deliberately separate: a failed reload
    // after a successful cancel must not be reported as a failed cancel, or
    // the user retries something that already happened.
    try {
      await _load();
      await auth.refreshSubscription();
    } catch (_) {
      if (mounted) {
        setState(() => _error = '已取消續訂，但畫面上的狀態可能不是最新的，請重新載入。');
      }
    }
  }

  Future<void> _confirmCancel(SubscriptionView view) async {
    final endsAt = formatTaiwanDate(view.entitlementEndsAt);
    await showSpiritDialog<void>(
      context: context,
      title: '取消續訂？',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x3,
        children: [
          Text(
            '取消後不會再自動扣款，訂閱功能仍可使用至 $endsAt。',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(height: SpiritText.leadingRelaxed),
          ),
          // Not a scare notice but a fact about the provider: ECPay cannot
          // re-enable a cancelled agreement, so "undo" means buying again,
          // and that charges immediately.
          const NoticeBox(
            tone: NoticeTone.warning,
            child: Text(
              '取消後無法直接恢復。若之後想繼續訂閱，需要重新刷卡建立新的訂閱，'
              '並於當下扣款；不過新的訂閱期間會接在上述日期之後，已付的天數不會損失。',
              style: TextStyle(
                fontSize: SpiritText.small,
                height: SpiritText.leadingRelaxed,
                color: SpiritColors.goldInk,
              ),
            ),
          ),
        ],
      ),
      actions: (dialogContext) => [
        SpiritButton(
          label: '維持訂閱',
          variant: SpiritButtonVariant.secondary,
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
        _CancelButton(
          onCancel: _cancel,
          onDone: () => Navigator.of(dialogContext).pop(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    // Beta closes /subscription, so every link to it is hidden. The cancel
    // button is not a link to it and stays: an agreement that is still
    // charging a card has to remain cancellable whatever this flag says.
    final beta = isBetaMode();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        SpiritCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x3,
            children: [
              Row(
                spacing: SpiritSpace.x3,
                children: [
                  const Icon(
                    Icons.credit_card,
                    size: SpiritSizes.iconLg,
                    color: SpiritColors.leaf,
                  ),
                  Expanded(
                    child: Text(
                      '訂閱狀態',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              if (_loading)
                const LoadingState(label: '載入訂閱資料…')
              else if (_error != null)
                ErrorStateView(message: _error!, onRetry: _load)
              else if (view != null)
                _SubscriptionDetails(view: view, amounts: _amounts, beta: beta),
              if (!_loading && _error == null && view != null)
                ..._actions(context, view, beta),
            ],
          ),
        ),
        // Outside the card, because this is a different kind of fact: money
        // that has not moved yet.
        if (_unpaid != null)
          DayPassInstructions(purchase: _unpaid!, showActions: false),
      ],
    );
  }

  List<Widget> _actions(
    BuildContext context,
    SubscriptionView view,
    bool beta,
  ) {
    final toPlans = SpiritButton(
      label: switch (view.kind) {
        SubscriptionViewKind.active => '變更訂閱方案',
        SubscriptionViewKind.unmanaged =>
          isDayPassPlanCode(view.planCode) ? '再購買天數' : '查看訂閱方案',
        SubscriptionViewKind.cancelled => '重新訂閱',
        SubscriptionViewKind.paymentFailed => '重新建立訂閱',
        _ => '查看訂閱方案',
      },
      onPressed: () => context.go(Routes.subscription),
    );

    return switch (view.kind) {
      SubscriptionViewKind.active => [
        if (!beta) toPlans,
        SpiritButton(
          label: '取消續訂',
          variant: SpiritButtonVariant.secondary,
          onPressed: () => _confirmCancel(view),
        ),
      ],
      // No cancel button: nothing is renewing, and the days are already
      // paid for. Buying more is the only action that would do anything.
      _ => beta ? const [] : [toPlans],
    };
  }
}

/// The dialog's destructive button, owning its own in-flight state.
///
/// Separate because `showSpiritDialog`'s actions are built once: a `setState`
/// on the card would not rebuild them, so 處理中… has to live here.
class _CancelButton extends StatefulWidget {
  const _CancelButton({required this.onCancel, required this.onDone});

  final Future<void> Function() onCancel;
  final VoidCallback onDone;

  @override
  State<_CancelButton> createState() => _CancelButtonState();
}

class _CancelButtonState extends State<_CancelButton> {
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    spacing: SpiritSpace.x2,
    children: [
      if (_error != null)
        Text(
          _error!,
          style: const TextStyle(
            fontSize: SpiritText.small,
            color: SpiritColors.dangerText,
          ),
        ),
      SpiritButton(
        label: '確認取消續訂',
        loadingLabel: '處理中…',
        loading: _busy,
        variant: SpiritButtonVariant.danger,
        onPressed: _busy
            ? null
            : () async {
                setState(() {
                  _busy = true;
                  _error = null;
                });
                try {
                  await widget.onCancel();
                  widget.onDone();
                } catch (error) {
                  if (mounted) {
                    setState(() {
                      _busy = false;
                      _error = error is String ? error : '取消失敗，請稍後再試。';
                    });
                  }
                }
              },
      ),
    ],
  );
}

/// What the card says in each state.
class _SubscriptionDetails extends StatelessWidget {
  const _SubscriptionDetails({
    required this.view,
    required this.amounts,
    required this.beta,
  });

  final SubscriptionView view;
  final Map<String, int>? amounts;
  final bool beta;

  @override
  Widget build(BuildContext context) {
    final meta = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed);

    List<Widget> free() => beta
        ? const [_BetaDetails()]
        : [const SpiritBadge('免費會員'), Text('目前未訂閱。訂閱後可解鎖完整功能。', style: meta)];

    switch (view.kind) {
      case SubscriptionViewKind.free:
        return _Stack(free());

      case SubscriptionViewKind.active:
        final plan = getSubscriptionPlan(view.planCode);
        // The transient state after buying a pass while subscribed: the
        // days are granted, and the agreement behind them is on its way
        // out but not cancelled yet. A "next charge date" here would name
        // the pass's expiry, which is not a billing date at all.
        final supersededByPass = isDayPassPlanCode(view.planCode);
        return _Stack([
          const SpiritBadge('訂閱中', tone: SpiritBadgeTone.complete),
          _PlanLine(planCode: view.planCode, amounts: amounts),
          if (supersededByPass)
            Text(
              '已購買的天數可使用至 ${formatTaiwanDate(view.entitlementEndsAt)}。'
              '先前的自動續訂仍在生效，系統會在一天內自動停止；也可以現在手動取消。',
              style: meta,
            )
          else if (view.nextChargeAt == null)
            // No date rather than the wrong one. The server withholds it
            // for a period it cannot read a billing date out of, and
            // inventing one here would put a promise on screen.
            Text(
              '本方案將${plan?.renewalLabel ?? ''}自動續訂。'
              '權益目前可使用至 ${formatTaiwanDate(view.entitlementEndsAt)}。',
              style: meta,
            )
          else
            Text(
              '本方案將${plan?.renewalLabel ?? ''}自動續訂，'
              '下一次扣款日約為 ${formatTaiwanDate(view.nextChargeAt)}。',
              style: meta,
            ),
        ]);

      case SubscriptionViewKind.unmanaged:
        final pass = isDayPassPlanCode(view.planCode);
        return _Stack([
          const SpiritBadge('使用中', tone: SpiritBadgeTone.complete),
          _PlanLine(planCode: view.planCode, amounts: amounts),
          Text(
            '${pass ? '一次付費，不會自動續訂。' : '目前權益不會自動續訂。'}'
            '權益可使用至 ${formatTaiwanDate(view.entitlementEndsAt)}，'
            '到期後恢復免費會員。'
            '${pass ? '可以隨時再買天數，新的天數會接在這個日期之後。' : ''}',
            style: meta,
          ),
        ]);

      case SubscriptionViewKind.cancelled:
        return _Stack([
          const SpiritBadge('已取消續訂'),
          _PlanLine(planCode: view.planCode, amounts: amounts),
          Text(
            '訂閱權益可使用至：${formatTaiwanDate(view.entitlementEndsAt)}。'
            '到期後恢復免費會員，不再自動扣款。',
            style: meta,
          ),
        ]);

      case SubscriptionViewKind.paymentFailed:
        return _Stack([
          const SpiritBadge('付款需要處理', tone: SpiritBadgeTone.danger),
          _PlanLine(planCode: view.planCode, amounts: amounts),
          Text('續訂付款未完成。可至訂閱頁重新建立訂閱，訂閱權益依後端狀態為準。', style: meta),
        ]);

      // `expired`, and anything a future state forgets to handle.
      case SubscriptionViewKind.expired:
        return _Stack(free());
    }
  }
}

class _Stack extends StatelessWidget {
  const _Stack(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x2,
    children: children,
  );
}

/// What the card says while nothing is for sale.
///
/// Replaces the two not-paying states only. A user who *does* hold a paid
/// period during beta -- an admin grant, or something bought before the flag
/// went on -- keeps seeing their real state, because it is still true and
/// because `active` is the one state with a cancel button: hiding it would
/// leave them no way to stop a renewal.
class _BetaDetails extends StatelessWidget {
  const _BetaDetails();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x2,
    children: [
      const SpiritBadge('公開測試中', tone: SpiritBadgeTone.complete),
      Text(
        'beta 期間所有付費功能免費開放，不需要訂閱，也不會向你收取費用。',
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
      ),
    ],
  );
}

class _PlanLine extends StatelessWidget {
  const _PlanLine({required this.planCode, required this.amounts});

  final String? planCode;
  final Map<String, int>? amounts;

  @override
  Widget build(BuildContext context) {
    final plan = getSubscriptionPlan(planCode);
    return Text(
      plan == null
          ? '目前方案 · ${planCode ?? '—'}'
          : '${plan.name} · ${formatPlanPrice(plan, amounts?[plan.code])}',
      style: const TextStyle(
        fontSize: SpiritText.small,
        fontWeight: FontWeight.w600,
        color: SpiritColors.ink,
      ),
    );
  }
}
