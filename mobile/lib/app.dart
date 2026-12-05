import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'auth/auth_controller.dart';
import 'config/env.dart';
import 'pages/adaptive_page.dart';
import 'pages/analysis_page.dart';
import 'pages/box_page.dart';
import 'pages/checkout_page.dart';
import 'pages/donation_page.dart';
import 'pages/home_page.dart';
import 'pages/impact_page.dart';
import 'pages/legal_pages.dart';
import 'pages/reply_page.dart';
import 'pages/subscription_page.dart';
import 'pages/subscription_result_page.dart';
import 'pages/user_page.dart';
import 'pages/wallet_page.dart';
import 'routes.dart';
import 'theme/app_theme.dart';

/// The app.
///
/// `AuthController` is created once and provided above the router, because
/// the router's own screens read it: it owns the `ApiClient`, so a screen
/// that rebuilt it would get a second HTTP client and a second sync.
class CastorApp extends StatefulWidget {
  const CastorApp({super.key});

  @override
  State<CastorApp> createState() => _CastorAppState();
}

class _CastorAppState extends State<CastorApp> {
  late final AuthController _auth;
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _auth = AuthController()..start();
    _router = _buildRouter();
  }

  @override
  void dispose() {
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider.value(
    value: _auth,
    child: MaterialApp.router(
      // Shown in the task switcher, so it is the brand name.
      title: '學益',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      // Light only, deliberately: the web has no dark theme, and the
      // cream and deep-teal pairing *is* the design. A generated dark
      // scheme would be a second, unreviewed look.
      themeMode: ThemeMode.light,
      locale: const Locale('zh', 'TW'),
      routerConfig: _router,
    ),
  );

  /// The routes, at the webapp's own paths.
  ///
  /// No redirect guarding: the web does not have one either. Every
  /// authenticated screen wraps its body in `AuthGuard`, which shows the
  /// sign-in card in place of the content -- so a user who follows a link
  /// to `/analysis` lands on `/analysis` and is asked to sign in there,
  /// rather than being bounced to a different screen and having to find
  /// their way back.
  GoRouter _buildRouter() => GoRouter(
    initialLocation: Routes.home,
    routes: [
      GoRoute(path: Routes.home, builder: (_, _) => const HomePage()),
      GoRoute(path: Routes.adaptive, builder: (_, _) => const AdaptivePage()),
      GoRoute(path: Routes.reply, builder: (_, _) => const ReplyPage()),
      GoRoute(path: Routes.analysis, builder: (_, _) => const AnalysisPage()),
      GoRoute(
        path: Routes.box,
        builder: (_, _) => const BoxPage(),
        routes: [
          // Nested, so the donation flow's back gesture returns to the
          // box rather than to wherever the user came from -- the web
          // gets this from the URL hierarchy.
          GoRoute(
            path: 'donation',
            builder: (_, state) => DonationPage(
              guardianId: int.tryParse(
                state.uri.queryParameters['guardianId'] ?? '',
              ),
              step: state.uri.queryParameters['step'],
            ),
          ),
        ],
      ),
      GoRoute(
        path: Routes.user,
        builder: (_, _) => const UserPage(),
        routes: [
          GoRoute(path: 'wallet', builder: (_, _) => const WalletPage()),
        ],
      ),
      GoRoute(
        path: Routes.subscription,
        builder: (_, _) => const SubscriptionPage(),
        routes: [
          // ECPay is told to come back to this path, which is why it
          // has to be spelled exactly as the web's is.
          GoRoute(
            path: 'result',
            builder: (_, state) =>
                SubscriptionResultPage(query: state.uri.queryParameters),
          ),
          GoRoute(
            path: 'checkout',
            builder: (_, state) {
              final extra = state.extra;
              return CheckoutPage(
                checkout: extra is CheckoutRequest ? extra : null,
              );
            },
          ),
        ],
      ),
      GoRoute(path: Routes.impact, builder: (_, _) => const ImpactPage()),
      GoRoute(path: Routes.contact, builder: (_, _) => const ContactPage()),
      GoRoute(path: Routes.terms, builder: (_, _) => const TermsPage()),
      GoRoute(path: Routes.privacy, builder: (_, _) => const PrivacyPage()),
    ],
    // A deep link to a path this build does not serve lands on the
    // landing page rather than on go_router's error screen, which names
    // the library and not the product.
    errorBuilder: (_, _) => const HomePage(),
    debugLogDiagnostics: false,
  );
}

/// Whether this build can sell anything.
///
/// Under beta mode the subscription screen is a notice instead of the plan
/// list, which is what `BetaNotice.tsx` does on the web. Here so the router
/// and the screen agree on one answer.
bool get sellingEnabled => !Env.betaMode;
