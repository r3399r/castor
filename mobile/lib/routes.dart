/// The app's paths, spelled exactly as the webapp's routes are.
///
/// Keeping them identical is not cosmetic. It means a link anyone shares,
/// a bug report that names a page, and a payment provider's return URL all
/// say the same thing on both halves of the product -- and it is what lets
/// `/subscription/result` be reachable here at all, since that is the path
/// ECPay is told to come back to.
///
/// The admin routes have no counterpart here and are deliberately absent.
class Routes {
  const Routes._();

  static const home = '/';
  static const adaptive = '/adaptive';
  static const reply = '/reply';
  static const analysis = '/analysis';
  static const box = '/box';
  static const boxDonation = '/box/donation';
  static const user = '/user';
  static const wallet = '/user/wallet';
  static const subscription = '/subscription';
  static const subscriptionResult = '/subscription/result';
  static const impact = '/impact';
  static const contact = '/contact';
  static const terms = '/terms';
  static const privacy = '/privacy';

  /// The in-app checkout. **No web counterpart**: on the web, starting a
  /// purchase submits a form that leaves the site for ECPay's own page, so
  /// there is no route to name. A phone has no page to leave, so the signed
  /// form is posted inside a WebView that lives at this path.
  static const checkout = '/subscription/checkout';
}
