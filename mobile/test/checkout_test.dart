import 'package:castor_mobile/pages/checkout_page.dart';
import 'package:flutter_test/flutter_test.dart';

/// The port of `webapp/lib/checkout.test.ts`.
///
/// What needs testing is not how a browser builds a form but that the signed
/// parameters reach the provider unaltered: they were signed server-side
/// with the merchant's HashKey, so anything added, renamed, dropped or
/// mangled here makes ECPay reject the order -- and it is rejected there,
/// as a failed payment, rather than failing in this app where it could be
/// caught.
void main() {
  const request = CheckoutRequest(
    action: 'https://payment-stage.ecpay.com.tw/Cashier/AioCheckOut/V5',
    params: {
      'MerchantID': '3002607',
      'MerchantTradeNo': 'castor20261205abcdef',
      'TotalAmount': '549',
      'ItemName': '學益 90 天方案',
      'CheckMacValue': 'A7F3C9D1E5B20486',
    },
    planName: '90 天',
    amount: 549,
  );

  test('posts to the action the server gave', () {
    final html = checkoutFormHtml(request);
    expect(html, contains('method="POST"'));
    expect(
      html,
      contains(
        'action="https://payment-stage.ecpay.com.tw/Cashier/AioCheckOut/V5"',
      ),
    );
  });

  test('carries every signed field, named and valued as it was signed', () {
    final html = checkoutFormHtml(request);
    for (final entry in request.params.entries) {
      expect(
        html,
        contains('name="${entry.key}" value="${entry.value}"'),
        reason: entry.key,
      );
    }
    // And nothing else: a field this app added would not be covered by
    // CheckMacValue.
    expect('<input'.allMatches(html), hasLength(request.params.length));
  });

  test('escapes a value that would otherwise end the attribute', () {
    // ECPay's own values are URL-safe, but they are written into HTML here:
    // a `"` in an unescaped attribute silently drops the rest of the field
    // and produces an invalid CheckMacValue rather than an error.
    final html = checkoutFormHtml(
      const CheckoutRequest(
        action: 'https://example.test/pay?a=1&b=2',
        params: {'ItemName': '90 "天" & more', 'CheckMacValue': 'x<y'},
        planName: '90 天',
        amount: 1,
      ),
    );
    expect(html, contains('value="90 &quot;天&quot; &amp; more"'));
    expect(html, contains('value="x&lt;y"'));
    expect(html, contains('action="https://example.test/pay?a=1&amp;b=2"'));
    // The raw forms must not survive anywhere in the document.
    expect(html, isNot(contains('value="90 "天"')));
  });

  test('submits itself, because the user has nothing to press', () {
    expect(checkoutFormHtml(request), contains(".submit()"));
  });
}
