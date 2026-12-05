library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/generated/contract.dart';
import '../auth/auth_controller.dart';
import '../config/env.dart';
import '../core/beta.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import 'brand_mark.dart';
import 'ui.dart';

/// The shared header, menu and footer -- `webapp/components/Navbar.tsx`,
/// `NavbarMenu.tsx`, `NavbarAuthButton.tsx` and `Footer.tsx`.
///
/// **Why a header with a menu and not a bottom navigation bar.** A
/// `NavigationBar` is the native idiom and would reach the four
/// destinations in one tap instead of two. The webapp's own mobile layout is
/// a header with a 32px menu icon that opens a panel of the same four
/// links, and matching it is what was asked for: someone who uses the site
/// on their phone and then installs this finds the same control in the same
/// corner. The four links are also not peer destinations in the way a
/// bottom bar implies -- 精靈養成 and 學習分析 are places you visit, while
/// 智慧練習 is where the time goes.
///
/// Signed out, the header shows only the sign-in button and no navigation,
/// exactly as `NavbarMenu` does: every one of the four needs an account.

/// One destination in the header menu.
class NavItem {
  const NavItem(this.label, this.path, this.icon);

  final String label;
  final String path;
  final IconData icon;
}

/// The four authenticated destinations, in the webapp's order.
///
/// 題庫 is commented out there and is left out here for the same reason.
/// The footer's three document screens are deliberately **not** in this
/// list -- they are reached from the footer, which is where a user and a
/// payment provider's reviewer look for them.
const navItems = <NavItem>[
  NavItem('智慧練習', Routes.adaptive, Icons.psychology_outlined),
  NavItem('作答記錄', Routes.reply, Icons.history_outlined),
  NavItem('學習分析', Routes.analysis, Icons.insights_outlined),
  NavItem('精靈養成', Routes.box, Icons.egg_outlined),
];

/// Which page background a screen wants.
///
/// The web has two: the landing page and the document pages sit on flat
/// cream, and the learning pages sit on the continuous top-to-bottom ramp
/// from cream through sage to misty green. `/analysis` says explicitly not
/// to restart that ramp per section, and the same holds for a scroll view --
/// which is why it is painted once, behind the whole body, rather than by
/// each card.
enum PageBackground { cream, learning }

/// A screen with the product's header and, optionally, its footer.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.child,
    this.background = PageBackground.learning,
    this.footer = true,
    this.scrollable = true,
    this.header = true,
    this.onRefresh,
  });

  final Widget child;
  final PageBackground background;

  /// Whether the product header sits above the body.
  ///
  /// False only while a practice set is open, which is what
  /// `AdaptivePageClient` does on the web: the deep-teal bar is 62px of a
  /// phone's height, the question and its options want all of it, and the
  /// menu it carries leads away from an unsubmitted set.
  final bool header;

  /// Whether the three document links and the copyright line close the
  /// screen. False for the practice screen, where the body is a fixed
  /// layout with its own action bar at the foot.
  final bool footer;

  /// Whether the shell scrolls its child. False for a screen that owns its
  /// own scrolling (a long list, or the practice layout).
  final bool scrollable;

  /// Pull to refresh. Null leaves the gesture off, which is right for a
  /// screen with nothing to re-fetch.
  final Future<void> Function()? onRefresh;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  bool _menuOpen = false;

  @override
  Widget build(BuildContext context) {
    final signedIn = context.select<AuthController, bool>(
      (a) => a.user != null,
    );

    Widget body = widget.child;
    if (widget.footer) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [body, const SiteFooter()],
      );
    }
    if (widget.scrollable) {
      body = SingleChildScrollView(
        // Always scrollable, so pull-to-refresh works on a screen whose
        // content is shorter than the viewport -- an empty 錯題本 is the
        // case that matters.
        physics: const AlwaysScrollableScrollPhysics(),
        child: body,
      );
    }
    if (widget.onRefresh != null) {
      body = RefreshIndicator(
        onRefresh: widget.onRefresh!,
        color: SpiritColors.canopy,
        backgroundColor: SpiritColors.paper,
        child: body,
      );
    }

    return Scaffold(
      backgroundColor: widget.background == PageBackground.cream
          ? SpiritColors.cream
          : null,
      body: DecoratedBox(
        decoration: widget.background == PageBackground.learning
            ? const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: SpiritColors.learningGradient,
                  stops: SpiritColors.learningGradientStops,
                ),
              )
            : const BoxDecoration(color: SpiritColors.cream),
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              if (widget.header)
                SiteHeader(
                  menuOpen: _menuOpen,
                  onToggleMenu: signedIn
                      ? () => setState(() => _menuOpen = !_menuOpen)
                      : null,
                ),
              if (widget.header && _menuOpen && signedIn)
                HeaderMenuPanel(
                  onNavigate: () => setState(() => _menuOpen = false),
                ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

/// `.site-header`: a flat deep-teal bar with a gold-tinted rule under it.
///
/// Height is 62 on a phone and 70 on a tablet, matching the web's mobile
/// and tablet values. The logo, the beta pill, the avatar and the menu
/// toggle are all the web's, in its order.
class SiteHeader extends StatelessWidget {
  const SiteHeader({super.key, this.menuOpen = false, this.onToggleMenu});

  final bool menuOpen;

  /// Null when there is nobody signed in, which is also when the web hides
  /// the toggle: the menu's four destinations all need an account.
  final VoidCallback? onToggleMenu;

  @override
  Widget build(BuildContext context) {
    final height = Breakpoints.isMedium(context)
        ? SpiritSizes.headerHeightTablet
        : SpiritSizes.headerHeight;

    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: SpiritColors.canopy,
        border: Border(bottom: BorderSide(color: SpiritColors.headerRule)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: SpiritSpace.containerSite,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: Breakpoints.gutter(context),
            ),
            child: Row(
              spacing: SpiritSpace.x3,
              children: [
                Expanded(child: _Logo()),
                const _AuthButton(),
                if (onToggleMenu != null)
                  IconButton(
                    onPressed: onToggleMenu,
                    // 32px square, and the glyph must stay 32px -- the web
                    // note warns that general button padding shrinking this
                    // SVG is the failure here.
                    iconSize: SpiritSizes.iconXl,
                    constraints: const BoxConstraints(
                      minWidth: SpiritSizes.minTouch,
                      minHeight: SpiritSizes.minTouch,
                    ),
                    padding: EdgeInsets.zero,
                    color: SpiritColors.lightMuted,
                    icon: Icon(menuOpen ? Icons.close : Icons.menu),
                    tooltip: '選單',
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '學益 - Learn for Good，回到首頁',
    child: InkWell(
      onTap: () => context.go(Routes.home),
      borderRadius: BorderRadius.circular(SpiritRadius.small),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: SpiritSpace.x2,
        children: [
          BrandMark.onDark(size: 32),
          Flexible(
            child: Text(
              '學益 - Learn for Good',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: SpiritColors.onDark,
                fontSize: SpiritText.subtitle,
                fontWeight: FontWeight.w700,
                letterSpacing: SpiritText.tracking(
                  SpiritText.trackingWideEm,
                  SpiritText.subtitle,
                ),
              ),
            ),
          ),
          // The beta marker, gold on the canopy green like the active
          // nav link, so it reads as part of the brand rather than as a
          // warning. Inside the logo row for the same reason the web
          // puts it inside the link: it must never be the thing that
          // wraps when the title runs out of room.
          if (isBetaMode()) const _BetaPill(),
        ],
      ),
    ),
  );
}

class _BetaPill extends StatelessWidget {
  const _BetaPill();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
    decoration: BoxDecoration(
      color: SpiritColors.betaPill,
      borderRadius: BorderRadius.circular(SpiritRadius.pill),
      border: Border.all(color: SpiritColors.betaPillBorder),
    ),
    child: Text(
      'beta',
      style: TextStyle(
        color: SpiritColors.gold,
        fontSize: 10,
        fontWeight: FontWeight.w700,
        height: SpiritText.leadingNormal,
        letterSpacing: SpiritText.tracking(0.08, 10),
      ),
    ),
  );
}

/// `NavbarAuthButton`: the avatar for a signed-in user, the sign-in button
/// for everyone else, and **nothing at all** while the session is being
/// restored.
///
/// The empty state is the part worth keeping: it used to render the sign-in
/// button disabled, which told already-signed-in visitors to sign in for as
/// long as the check took. Sized to the avatar rather than the button
/// because that is the case where a late size change would be visible.
class _AuthButton extends StatelessWidget {
  const _AuthButton();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();

    if (auth.loading) {
      return const SizedBox(
        width: SpiritSizes.controlNav,
        height: SpiritSizes.controlNav,
      );
    }

    final user = auth.user;
    if (user == null) {
      return SpiritButton(
        label: 'Google 登入',
        size: SpiritButtonSize.sm,
        variant: SpiritButtonVariant.secondary,
        onPressed: () => auth.login(),
      );
    }

    final photo = user.photoURL;
    final initial = _initialOf(user.displayName ?? user.email);

    return Semantics(
      button: true,
      label: '個人資料',
      child: InkWell(
        onTap: () => context.go(Routes.user),
        customBorder: const CircleBorder(),
        child: Container(
          width: SpiritSizes.controlNav,
          height: SpiritSizes.controlNav,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: SpiritColors.selectedOnDark,
            // 2px gold, which is the header's own override of the shared
            // avatar border.
            border: Border.all(color: SpiritColors.gold, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: photo == null
              ? Center(
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: SpiritColors.onDark,
                      fontSize: SpiritText.small,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              : CachedNetworkImage(
                  imageUrl: photo,
                  fit: BoxFit.cover,
                  // A Google avatar URL can 403 once the signed URL behind
                  // it rotates, and an avatar that fails must not leave a
                  // broken box in the header.
                  errorWidget: (_, _, _) => Center(
                    child: Text(
                      initial,
                      style: const TextStyle(
                        color: SpiritColors.onDark,
                        fontSize: SpiritText.small,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// The panel the menu icon opens: the four destinations, stacked, with the
/// current one in gold.
/// The first character of a name, for the avatar fallback.
///
/// By rune rather than by code unit: a display name beginning with an emoji
/// or any other astral character would otherwise be cut in half and render
/// as a replacement glyph. `?` when there is nothing to take -- a Firebase
/// user may have neither a name nor an email if they signed in with a
/// provider that gave us neither.
String _initialOf(String? value) {
  if (value == null || value.isEmpty) return '?';
  return String.fromCharCode(value.runes.first).toUpperCase();
}

class HeaderMenuPanel extends StatelessWidget {
  const HeaderMenuPanel({super.key, required this.onNavigate});

  final VoidCallback onNavigate;

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).uri.path;

    return Material(
      color: SpiritColors.canopy,
      child: Column(
        children: [
          for (final item in navItems)
            _MenuRow(
              item: item,
              // `startsWith` as well as equality, so a nested route keeps
              // its parent highlighted -- the web's `isActive` does the
              // same, and /box/donation is the case.
              active:
                  location == item.path || location.startsWith('${item.path}/'),
              onTap: () {
                onNavigate();
                context.go(item.path);
              },
            ),
          const Divider(color: SpiritColors.lineOnDark),
          _MenuRow(
            item: const NavItem('個人資料', Routes.user, Icons.person_outline),
            active: location.startsWith(Routes.user),
            onTap: () {
              onNavigate();
              context.go(Routes.user);
            },
          ),
          const SizedBox(height: SpiritSpace.x2),
        ],
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.item,
    required this.active,
    required this.onTap,
  });

  final NavItem item;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: active,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: SpiritSizes.minTouch),
        padding: EdgeInsets.symmetric(
          horizontal: Breakpoints.gutter(context),
          vertical: SpiritSpace.x3,
        ),
        child: Row(
          spacing: SpiritSpace.x3,
          children: [
            Icon(
              item.icon,
              size: SpiritSizes.iconMd,
              color: active ? SpiritColors.gold : SpiritColors.lightMuted,
            ),
            Expanded(
              child: Text(
                item.label,
                style: TextStyle(
                  fontSize: SpiritText.small,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? SpiritColors.gold : SpiritColors.lightMuted,
                ),
              ),
            ),
            // The gold underline the web draws under the active link,
            // turned on its side: a 3px bar is the one piece of the
            // active state that survives the layout change.
            if (active)
              Container(
                width: 24,
                height: 3,
                decoration: BoxDecoration(
                  color: SpiritColors.gold,
                  borderRadius: BorderRadius.circular(SpiritRadius.pill),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// `Footer`, learning variant.
///
/// The three links are the only navigation to the contact, terms and
/// privacy screens -- they are deliberately absent from the menu, and this
/// row is where a user (and a payment provider's reviewer) looks for them.
class SiteFooter extends StatelessWidget {
  const SiteFooter({super.key});

  static const _links = <(String, String)>[
    ('聯絡我們', Routes.contact),
    ('使用者條款', Routes.terms),
    ('隱私權政策', Routes.privacy),
  ];

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: SpiritColors.learningFooter,
    padding: EdgeInsets.only(
      top: 34,
      bottom: 26 + MediaQuery.viewPaddingOf(context).bottom,
      left: SpiritSpace.x6,
      right: SpiritSpace.x6,
    ),
    child: Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: SpiritSpace.x8,
          runSpacing: SpiritSpace.x2,
          children: [
            for (final (label, path) in _links)
              InkWell(
                onTap: () => context.go(path),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: SpiritSpace.x2),
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: SpiritText.small,
                      color: SpiritColors.learningFooterLink,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: SpiritSpace.x4),
        const Text(
          '© 2026 celestial studio. All rights reserved.',
          style: TextStyle(
            fontSize: SpiritText.caption,
            color: SpiritColors.learningFooterCopyright,
          ),
        ),
        // The build this came from, so a bug report names it. The web
        // sends the same number as `x-api-version` on every request;
        // here it is also printed, because a user can read a screen to
        // us far more easily than they can read a request header.
        const SizedBox(height: SpiritSpace.x1),
        const Text(
          'v$kAppVersion',
          style: TextStyle(
            fontSize: SpiritText.micro,
            color: SpiritColors.learningFooterCopyright,
          ),
        ),
      ],
    ),
  );
}

/// `AuthGuard`, learning variant.
///
/// Three states, and the middle one is the point: while the session is
/// being restored this shows 載入中… rather than the sign-in prompt, because
/// a signed-in user who sees 請先登入 on every cold start learns to distrust
/// the app.
class AuthGuard extends StatelessWidget {
  const AuthGuard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();

    if (auth.loading) return const LoadingState();

    if (auth.user == null) {
      return PageBody(
        child: SpiritCard(
          padding: const EdgeInsets.all(SpiritSpace.x12),
          child: Column(
            spacing: SpiritSpace.x6,
            children: [
              const Text(
                '請先登入以使用此功能',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: SpiritText.body,
                  fontWeight: FontWeight.w500,
                  color: SpiritColors.ink,
                ),
              ),
              SpiritButton(label: 'Google 登入', onPressed: () => auth.login()),
              if (auth.signInError != null)
                Text(
                  auth.signInError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: SpiritText.small,
                    color: SpiritColors.dangerText,
                  ),
                ),
              if (!Env.hasFirebaseConfig)
                const NoticeBox(
                  tone: NoticeTone.warning,
                  child: Text(
                    '這個版本沒有帶入 Firebase 設定（--dart-define），所以無法登入。'
                    '請看 mobile/README.md 的設定說明。',
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return child;
  }
}
