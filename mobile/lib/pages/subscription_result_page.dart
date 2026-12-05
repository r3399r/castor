import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/generated/models.dart';
import '../auth/auth_controller.dart';
import '../core/number_format.dart';
import '../core/subscription.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/day_pass_instructions.dart';
import '../widgets/ui.dart';

/// 付款結果 -- `webapp/app/subscription/result/SubscriptionResultClient.tsx`.
///
/// **Nothing in the query string is trusted, or even read for its value.**
/// ECPay returns the browser (here, the WebView) to this path with no result
/// and no signature; the real notification goes server-to-server to
/// `ReturnURL`. So this screen finds out what happened by asking our own API,
/// which is also the only trustworthy source.
///
/// ECPay's redirect and that notification race, and the redirect usually
/// wins. So 「not subscribed」 a moment after paying is the normal case, not
/// an error: the screen waits rather than announcing a failure it cannot
/// know about. Giving up only stops the polling -- it never claims the
/// payment failed, because from here that is indistinguishable from a slow
/// webhook.
class SubscriptionResultPage extends StatefulWidget {
  const SubscriptionResultPage({super.key, required this.query});

  /// The query ECPay left on the return URL.
  ///
  /// Kept as a field, and deliberately not used to decide anything: it is
  /// here so a future log line can name the order the user came back from.
  /// A decision made from it would be a decision made from an unsigned
  /// value supplied by the browser.
  final Map<String, String> query;

  @override
  State<SubscriptionResultPage> createState() => _SubscriptionResultPageState();
}

/// How long to keep asking whether the payment landed.
const _pollAttempts = 12;
const _pollInterval = Duration(milliseconds: 1500);

sealed class _Outcome {
  const _Outcome();
}

class _Waiting extends _Outcome {
  const _Waiting();
}

class _Active extends _Outcome {
  const _Active({required this.plan, required this.expiresAt});
  final String? plan;
  final String? expiresAt;
}

/// A day pass whose code has been issued and not yet paid.
///
/// A terminal state for this screen: nothing is coming for hours or days, so
/// polling would only burn requests and end on a timeout message that reads
/// as a failure.
class _Awaiting extends _Outcome {
  const _Awaiting(this.purchase);
  final DayPassPurchase purchase;
}

class _Timeout extends _Outcome {
  const _Timeout();
}

class _SubscriptionResultPageState extends State<SubscriptionResultPage> {
  _Outcome _outcome = const _Waiting();

  /// Bumped to abandon an in-flight run, so a retry does not race the
  /// previous one and a disposed screen stops writing state.
  int _run = 0;

  bool _started = false;

  /// Starts the poll, once, as soon as the auth controller has answered.
  ///
  /// It waits on that deliberately: polling `/subscription/me` before the
  /// token exists is a guaranteed 401 twelve times over, and the user
  /// arriving here has just come back from the payment page -- the one
  /// moment when the controller may still be re-reading the token.
  void _begin() {
    if (_started) return;
    final auth = context.read<AuthController>();
    if (auth.loading) return;
    _started = true;
    if (auth.user == null) {
      setState(() => _outcome = const _Timeout());
    } else {
      _poll();
    }
  }

  @override
  void dispose() {
    _run += 1;
    super.dispose();
  }

  Future<void> _poll() async {
    final auth = context.read<AuthController>();
    final run = ++_run;
    setState(() => _outcome = const _Waiting());

    for (var attempt = 0; attempt < _pollAttempts; attempt += 1) {
      if (_run != run) return;
      try {
        final status = await auth.api.getApiSubscriptionMe();
        if (status.active) {
          if (_run != run) return;
          setState(
            () => _outcome = _Active(
              plan: status.plan,
              expiresAt: status.expiresAt,
            ),
          );
          // So every gated screen elsewhere stops showing its locked state
          // without the user having to restart the app.
          await auth.refreshSubscription();
          return;
        }

        // Not subscribed yet -- which for a counter or transfer payment is
        // simply the truth, and will stay true until they go and pay.
        // Showing them the number beats telling them nothing arrived.
        final purchases = await auth.api.getApiPaymentPurchases();
        final unpaid = _findUnpaidPass(purchases.data);
        // Only once the code exists: a `created` row has nothing to show
        // yet, so the loop keeps waiting for ECPay to issue one.
        if (unpaid != null && unpaid.status == 'awaiting') {
          if (_run != run) return;
          setState(() => _outcome = _Awaiting(unpaid));
          return;
        }
      } catch (_) {
        // Keep polling: one failed read says nothing about the payment.
      }
      await Future<void>.delayed(_pollInterval);
    }

    if (_run == run && mounted) setState(() => _outcome = const _Timeout());
  }

  /// The newest day-pass purchase still waiting to be paid, if any.
  ///
  /// Checked before concluding anything, because for ATM and store payments
  /// the subscription poll can only ever time out -- the money has not
  /// moved, and 「尚未收到付款結果」 is the wrong thing to tell somebody who
  /// has not been to the counter yet.
  ///
  /// `created` counts as waiting too: ECPay posts the code to our server a
  /// moment after the order, so that is the gap between the redirect and the
  /// notification, and the right answer is to look again rather than to
  /// conclude anything.
  static DayPassPurchase? _findUnpaidPass(List<DayPassPurchase> purchases) {
    for (final purchase in purchases) {
      if (purchase.choosePayment != 'Credit' &&
          (purchase.status == 'awaiting' || purchase.status == 'created')) {
        return purchase;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final authLoading = context.select<AuthController, bool>((a) => a.loading);
    // Deferred by a frame because [_begin] calls `setState`, which is not
    // allowed during a build.
    if (!_started && !authLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _begin();
      });
    }

    return AppShell(
      child: PageBody(
        child: _body(context, authLoading || _outcome is _Waiting),
      ),
    );
  }

  Widget _body(BuildContext context, bool waiting) {
    final body = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed);

    if (waiting) {
      return SpiritPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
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
                    color: SpiritColors.teal,
                  ),
                  Expanded(
                    child: Text(
                      '正在確認付款結果，請稍候…',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
            ),
            Text('這個畫面會自動更新，請不要關閉。', style: body),
          ],
        ),
      );
    }

    return switch (_outcome) {
      _Awaiting(purchase: final purchase) => DayPassInstructions(
        purchase: purchase,
      ),

      _Active(plan: final plan, expiresAt: final expiresAt) => SpiritPanel(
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
                    Icons.check_circle,
                    size: SpiritSizes.iconMd,
                    color: SpiritColors.success,
                  ),
                  Expanded(
                    child: Text(
                      '訂閱已開通，謝謝你的支持。',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              '目前方案：${getSubscriptionPlan(plan)?.name ?? plan ?? '訂閱方案'}'
              '${expiresAt == null ? '' : '，本期可使用至 ${formatTaiwanDate(expiresAt)}。'}',
              style: body,
            ),
            Row(
              spacing: SpiritSpace.x3,
              children: [
                Expanded(
                  child: SpiritButton(
                    label: '看看進階學習分析',
                    onPressed: () => context.go(Routes.analysis),
                  ),
                ),
                Expanded(
                  child: SpiritButton(
                    label: '管理訂閱',
                    variant: SpiritButtonVariant.secondary,
                    onPressed: () => context.go(Routes.user),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),

      // `timeout`, and the signed-out case. Deliberately not phrased as a
      // failure: from here a cancelled payment and a slow webhook look the
      // same, so the screen says what it knows and what each case means.
      _ => SpiritPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: SpiritSpace.x3,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                '尚未收到付款結果。',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Text(
              '如果你已經完成刷卡，款項通常會在幾分鐘內確認，'
              '可以稍後再回到個人資料頁查看；'
              '若你在付款頁面取消，則不會有任何扣款。',
              style: body,
            ),
            Row(
              spacing: SpiritSpace.x3,
              children: [
                Expanded(
                  child: SpiritButton(
                    label: '再確認一次',
                    icon: Icons.refresh,
                    variant: SpiritButtonVariant.secondary,
                    onPressed: _poll,
                  ),
                ),
                Expanded(
                  child: SpiritButton(
                    label: '回到訂閱方案',
                    variant: SpiritButtonVariant.secondary,
                    onPressed: () => context.go(Routes.subscription),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    };
  }
}
