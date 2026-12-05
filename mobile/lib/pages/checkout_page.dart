import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../api/generated/models.dart';
import '../config/env.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/ui.dart';

/// What the subscription screen hands to the checkout screen.
///
/// The signed order, plus the two things the screen needs to describe what
/// is being paid for while ECPay's page loads. It is passed as `extra`
/// rather than in the URL: the parameters are a signed set, and a signed set
/// in a deep link is a signed set that can be replayed from a chat message.
class CheckoutRequest {
  const CheckoutRequest({
    required this.action,
    required this.params,
    required this.planName,
    required this.amount,
  });

  CheckoutRequest.fromResponse(
    PostApiPaymentCheckoutResponse response, {
    required this.planName,
    required this.amount,
  }) : action = response.action,
       params = response.params;

  /// ECPay's checkout URL.
  final String action;

  /// The signed fields, named as ECPay names them. **Posted verbatim**:
  /// `CheckMacValue` signs the rest, so adding, dropping or editing one
  /// invalidates it and the order is rejected.
  final Map<String, String> params;

  final String planName;
  final int amount;
}

/// The payment step -- the one screen with **no web counterpart**.
///
/// On the web `lib/checkout.ts` builds a hidden form and submits it, so the
/// browser leaves the site for ECPay's domain and comes back to
/// `/subscription/result`. An app has no browser to hand over, and the two
/// alternatives both fail:
///
///   * an external browser (`url_launcher`) cannot POST, and the signed set
///     must be POSTed -- ECPay's checkout takes no query string;
///   * a `fetch` cannot be used at all, because the cardholder has to type
///     their card number on ECPay's own page, under ECPay's own
///     certificate. That is the whole security model of the thing.
///
/// So: an in-app `WebView` whose first document is a form that posts itself.
/// The page the user types into is served by ECPay over TLS exactly as on
/// the web; this app only gets it there.
///
/// **This screen never sees the result**, and does not try to. ECPay returns
/// the browser to `ClientBackURL`, which carries no result and no signature
/// -- the real notification goes server-to-server to `ReturnURL`. So when
/// navigation reaches that URL this screen stops it, leaves the WebView, and
/// sends the user to the app's own result screen, which asks our API what
/// happened. The web's result page works the same way and says so.
class CheckoutPage extends StatefulWidget {
  const CheckoutPage({super.key, required this.checkout});

  /// Null when this route was reached without one -- a deep link, or a
  /// restored route after the process was killed. There is nothing to pay
  /// for then, and a WebView posting an empty form would land on an ECPay
  /// error page in Chinese that names neither this app nor the plan.
  final CheckoutRequest? checkout;

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  WebViewController? _controller;
  bool _loading = true;
  String? _error;

  /// Where ECPay sends the browser when the payment page is finished with.
  ///
  /// Built from the same two pieces the backend builds it from
  /// (`clientBackUrl()` in `backend_new/src/lib/ecpay.ts`:
  /// `${BASE_URL}/subscription/result`), which is why a stack pointed at a
  /// test deployment still matches: both ends read the same base.
  static final Uri _clientBackUrl = Uri.parse(
    '${Env.apiBaseUrl}/subscription/result',
  );

  @override
  void initState() {
    super.initState();
    final checkout = widget.checkout;
    if (checkout != null) _start(checkout);
  }

  void _start(CheckoutRequest checkout) {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(SpiritColors.paper)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onNavigationRequest: (request) {
            final target = Uri.tryParse(request.url);
            if (target != null && _isClientBack(target)) {
              _finish(target);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onHttpError: (error) {
            // ECPay rejecting the order (a stale `MerchantTradeDate`, a
            // signature that no longer matches) arrives as a 4xx on their
            // own page, which is theirs to explain. Only a failure to
            // reach it at all is reported here.
            if (error.response?.statusCode == 404 && mounted) {
              setState(() {
                _loading = false;
                _error = '找不到付款頁面，請回到訂閱方案重新開始。';
              });
            }
          },
          onWebResourceError: (error) {
            // `isForMainFrame` is nullable and null on platforms that do
            // not report it; only a stated `false` -- an image or a script
            // inside ECPay's page -- is ignored.
            if (!mounted || error.isForMainFrame == false) return;
            setState(() {
              _loading = false;
              _error = '無法連上付款頁面，請確認網路後再試一次。';
            });
          },
        ),
      );

    // The form, as its own document.
    //
    // `loadHtmlString` rather than `loadRequest`: `loadRequest` can only
    // GET, and a POST body built by `WebViewRequest` would not carry the
    // browser through ECPay's own redirects. The document is tiny and its
    // only script submits the form -- nothing is read from it.
    //
    // `baseUrl` is ECPay's origin so the form posts same-origin rather than
    // from an opaque `about:blank`, which iOS treats differently from
    // Android.
    controller.loadHtmlString(
      checkoutFormHtml(checkout),
      baseUrl: Uri.parse(checkout.action).origin,
    );

    setState(() => _controller = controller);
  }

  /// Whether a navigation is ECPay handing the browser back to us.
  ///
  /// Path-based, not a full string compare: ECPay appends its own query
  /// string to `ClientBackURL` on some payment methods, and the scheme or a
  /// trailing slash can differ from what was signed.
  bool _isClientBack(Uri target) =>
      target.host == _clientBackUrl.host &&
      target.path.replaceAll(RegExp(r'/$'), '') == _clientBackUrl.path;

  /// Leaves the WebView for the app's own result screen.
  ///
  /// The query is forwarded as ECPay left it. Nothing in it is trusted --
  /// the result screen asks our API -- but `MerchantTradeNo` in it is what
  /// lets that screen name the right purchase on the first try instead of
  /// guessing from the newest row.
  void _finish(Uri target) {
    if (!mounted) return;
    context.go(
      Uri(
        path: Routes.subscriptionResult,
        queryParameters: target.queryParameters.isEmpty
            ? null
            : target.queryParameters,
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final checkout = widget.checkout;

    if (checkout == null) {
      return AppShell(
        child: PageBody(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x4,
            children: [
              const PageHeading(
                title: '沒有進行中的付款',
                subtitle: '這個畫面只會在選好方案、按下付款之後出現。',
              ),
              SpiritButton(
                label: '回到訂閱方案',
                onPressed: () => context.go(Routes.subscription),
              ),
            ],
          ),
        ),
      );
    }

    final controller = _controller;
    final error = _error;

    return Scaffold(
      backgroundColor: SpiritColors.paper,
      appBar: AppBar(
        backgroundColor: SpiritColors.paper,
        surfaceTintColor: Colors.transparent,
        title: Text('${checkout.planName} · NT\$${checkout.amount}'),
        titleTextStyle: const TextStyle(
          fontSize: SpiritText.subtitle,
          fontWeight: FontWeight.w600,
          color: SpiritColors.ink,
        ),
        // The payment page is a flow, not a tab: 取消付款 rather than a back
        // arrow, because leaving here abandons an order rather than going
        // up a level. The order stays `created` and expires on its own; no
        // card has been charged.
        leading: IconButton(
          icon: const Icon(Icons.close),
          color: SpiritColors.muted,
          tooltip: '取消付款',
          onPressed: () => context.go(Routes.subscription),
        ),
      ),
      body: SafeArea(
        child: Stack(
          children: [
            if (error == null && controller != null)
              WebViewWidget(controller: controller),
            if (error != null)
              PageBody(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: SpiritSpace.x4,
                  children: [
                    ErrorStateView(message: error),
                    SpiritButton(
                      label: '回到訂閱方案',
                      variant: SpiritButtonVariant.secondary,
                      onPressed: () => context.go(Routes.subscription),
                    ),
                  ],
                ),
              ),
            // Over the WebView rather than instead of it: the form posts
            // itself and ECPay's page then redirects a couple of times, and
            // a white rectangle through all of that reads as a hang on a
            // slow connection.
            if (_loading && error == null)
              const Positioned.fill(
                child: ColoredBox(
                  color: SpiritColors.paper,
                  child: LoadingState(label: '正在前往綠界付款頁面…'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A self-submitting form carrying the signed order, as its own document.
///
/// Top-level and public because `test/checkout_test.dart` asserts the one
/// property that matters here: every signed field reaches ECPay named and
/// valued exactly as the server signed it. `CheckMacValue` signs the rest of
/// the set, so a field added, renamed, dropped or mangled makes the order
/// invalid -- and it fails at ECPay, as a rejected order, not here.
///
/// The values are ECPay's own and already URL-safe, but they are written
/// into HTML here, so they are escaped anyway: a `"` in an unescaped
/// attribute would end the attribute and silently drop the rest of the
/// field, producing an invalid `CheckMacValue` rather than an error.
String checkoutFormHtml(CheckoutRequest checkout) {
  // Attribute mode, not the default: every value here goes into a
  // double-quoted attribute, so `&`, `<`, `>` and `"` are what have to be
  // escaped. The default mode also escapes `/`, which is valid HTML but
  // turns ECPay's own URL into `https:&#47;&#47;...` in anything that reads
  // this document -- a log line, a bug report -- for no gain.
  String escape(String value) =>
      const HtmlEscape(HtmlEscapeMode.attribute).convert(value);

  final fields = StringBuffer();
  for (final entry in checkout.params.entries) {
    fields.writeln(
      '<input type="hidden" name="${escape(entry.key)}" '
      'value="${escape(entry.value)}">',
    );
  }
  return '''
<!DOCTYPE html>
<html lang="zh-Hant">
<head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>前往付款</title></head>
<body style="background:#FFFDF8">
<form id="checkout" method="POST" action="${escape(checkout.action)}">
$fields</form>
<script>document.getElementById('checkout').submit();</script>
</body></html>
''';
}
