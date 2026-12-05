import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../api/api_client.dart';
import '../api/generated/api.dart';
// `User` is the admin user row in the generated models and the signed-in
// account in firebase_auth. Hiding it here rather than prefixing the whole
// import: this file wants the Firebase one, and nothing in it reads the
// admin listing's row.
import '../api/generated/models.dart' hide User;
import '../api/requests.dart';
import '../config/env.dart';

/// Who is signed in, what they are entitled to, and whether they may
/// practise.
///
/// The port of `webapp/contexts/AuthContext.tsx`. Its three-state contracts
/// are the part to preserve, and they are preserved exactly:
///
///  * [subscription] is null until `POST /user/sync` answers, and null means
///    **not known yet**, which is not "not subscribed". A gated block should
///    wait rather than flash its locked state. Read it through
///    `resolveEntitlement` (`lib/core/beta.dart`), not by testing
///    `.entitled`: a screen that tested the field would keep its paywall
///    through beta, which is what those functions exist to prevent.
///  * [me] is the same deal for the caller's own user row. The one field
///    anything reads off it is `beta`, through `resolvePracticeAccess`. It
///    comes from the same sync response, so it costs no request of its own.
///  * [me] is **not** refreshed by [refreshSubscription], which reads
///    `GET /subscription/me` and knows nothing about that row: an admin who
///    toggles someone's invite mid-session is seen after a restart, and the
///    server's own 403 is what actually enforces it either way.
///
/// What is different from the web, and why:
///
///  * Sign-in is `google_sign_in` plus `signInWithCredential`, because
///    `signInWithPopup` has no mobile equivalent. The in-app-browser warning
///    the webapp shows has no counterpart either -- that warning exists
///    because Google refuses OAuth inside Facebook's and Line's webviews,
///    and this app is not one.
///  * The ID token is held here in memory rather than in `sessionStorage`,
///    and [tokenProvider] is what hands it to [ApiClient]. Nothing writes it
///    to disk: `firebase_auth` persists the *refresh* token in the
///    platform's own keychain, which is what keeps someone signed in across
///    launches, and a copy of the short-lived ID token beside it would be a
///    credential in a file for no gain.
class AuthController extends ChangeNotifier {
  AuthController({FirebaseAuth? auth, GoogleSignIn? googleSignIn})
    : _auth = auth ?? FirebaseAuth.instance,
      _googleSignIn =
          googleSignIn ??
          GoogleSignIn(
            scopes: const ['email', 'profile'],
            // Empty is treated as absent by the plugin. On Android the
            // server client id is what makes the returned ID token
            // addressed to Firebase rather than to the Android client; on
            // iOS it is read from the bundle's URL scheme instead, so a
            // build without it is still correct there.
            serverClientId: Env.googleSignInServerClientId.isEmpty
                ? null
                : Env.googleSignInServerClientId,
          );

  final FirebaseAuth _auth;
  final GoogleSignIn _googleSignIn;

  late final ApiClient apiClient = ApiClient(tokenProvider: tokenProvider);
  late final CastorApi api = CastorApi(apiClient);

  StreamSubscription<User?>? _subscriptionToIdToken;

  User? _user;
  PostApiUserSyncResponse? _me;
  PostApiUserSyncResponseSubscription? _subscription;
  bool _loading = true;
  String? _token;

  /// A sign-in that failed for a reason worth telling the user about.
  ///
  /// The webapp logs to the console and shows nothing, which is survivable
  /// on a desktop with devtools and useless on a phone. A cancelled sign-in
  /// is not an error and leaves this null.
  String? _signInError;

  User? get user => _user;
  bool get loading => _loading;
  String? get signInError => _signInError;

  /// The caller's own user row, or null until sync has answered.
  PostApiUserSyncResponse? get me => _me;

  /// The caller's subscription, or null until sync has answered.
  ///
  /// Typed as sync's own shape rather than `SubscriptionStatus`, because the
  /// two sources of this value do not send the same fields: sync omits
  /// `autoRenew`, while [refreshSubscription] reads `GET /subscription/me`,
  /// which carries it. Four fields is what a consumer can actually rely on.
  /// Nothing reads `autoRenew` from here -- the two screens that need it
  /// fetch `/subscription/me` themselves, because being charged again is a
  /// question about billing rather than about access.
  PostApiUserSyncResponseSubscription? get subscription => _subscription;

  /// The record shapes `lib/core/beta.dart` takes, so no screen reads the
  /// underlying field.
  ({bool entitled})? get entitlementInput =>
      _subscription == null ? null : (entitled: _subscription!.entitled);

  ({bool beta})? get practiceInput => _me == null ? null : (beta: _me!.beta);

  /// Starts listening for the signed-in user.
  ///
  /// Called once, from `main`, after `Firebase.initializeApp`. Separate from
  /// the constructor so a test can build the controller without a platform
  /// channel behind it.
  void start() {
    var initialized = false;
    _subscriptionToIdToken = _auth.idTokenChanges().listen((
      firebaseUser,
    ) async {
      if (firebaseUser != null) {
        _user = firebaseUser;
        _token = await firebaseUser.getIdToken();
        if (!initialized) {
          initialized = true;
          // Awaited rather than fired and forgotten, unlike the webapp's
          // version: `loading` has to stay true until the three-state nulls
          // are resolved, or every gated screen renders its "not known yet"
          // state for a frame and then rebuilds. On the web that frame is
          // invisible; on a phone it is the whole of a cold start.
          await _sync();
        }
      } else {
        initialized = false;
        _user = null;
        _me = null;
        _subscription = null;
        _token = null;
      }
      _loading = false;
      notifyListeners();
    });
  }

  Future<void> _sync() async {
    try {
      final synced = await api.postApiUserSync(body: emptyBody);
      _me = synced;
      _subscription = synced.subscription;
    } on Object catch (error, stack) {
      // Reported, not rethrown. Sync failing leaves the user signed in with
      // the three-state nulls unresolved, which every gated screen already
      // renders as "waiting" -- the alternative, signing them out, would
      // make a flaky network look like a lost account.
      debugPrint('POST /user/sync failed: $error\n$stack');
    }
  }

  /// Re-reads entitlement without signing in again.
  ///
  /// Sync runs once per sign-in, so without this the value stays whatever it
  /// was when the session started -- and the moment it is most wrong is
  /// right after someone pays, when every gated block would still show them
  /// its locked state.
  ///
  /// Reads `/subscription/me` rather than re-running sync: sync also upserts
  /// the user row, and this only needs to know what they are entitled to.
  /// Returns rather than throws on failure, because the caller's job
  /// (telling the user their payment went through) is not the same as this
  /// one.
  Future<void> refreshSubscription() async {
    if (_user == null) return;
    try {
      final status = await api.getApiSubscriptionMe();
      _subscription = PostApiUserSyncResponseSubscription(
        active: status.active,
        plan: status.plan,
        expiresAt: status.expiresAt,
        entitled: status.entitled,
      );
      notifyListeners();
    } on Object catch (error) {
      debugPrint('Failed to refresh subscription: $error');
    }
  }

  /// Re-reads the user's own row: points, name, and the closed-beta flag.
  ///
  /// The webapp has no equivalent, because it reloads the page often enough
  /// not to need one. An app does not reload, so the points balance after a
  /// practice session, a redeem or an invest would otherwise stay at
  /// whatever it was at launch -- and the balance is on the header of two
  /// screens.
  Future<void> refreshMe() async {
    if (_user == null) return;
    try {
      _me = await api.postApiUserSync(body: emptyBody);
      _subscription = _me!.subscription;
      notifyListeners();
    } on Object catch (error) {
      debugPrint('Failed to refresh the user row: $error');
    }
  }

  /// The Firebase ID token, for [ApiClient].
  ///
  /// `forceRefresh` is the 401 path: an ID token lives an hour and a
  /// backgrounded app can come back long after that, so this is the normal
  /// case on a phone rather than the rare one.
  Future<String?> tokenProvider({bool forceRefresh = false}) async {
    final current = _auth.currentUser;
    if (current == null) return null;
    if (!forceRefresh && _token != null) return _token;
    try {
      _token = await current.getIdToken(forceRefresh);
      return _token;
    } on Object catch (error) {
      debugPrint('Failed to read an ID token: $error');
      return null;
    }
  }

  /// Signs in with Google.
  ///
  /// Returns true when a user is signed in afterwards. A cancelled sign-in
  /// returns false and sets no error -- the user did that on purpose.
  Future<bool> login() async {
    _signInError = null;
    if (!Env.hasFirebaseConfig) {
      _signInError = '這個版本沒有設定登入資訊，請用帶有 Firebase 設定的版本。';
      notifyListeners();
      return false;
    }
    try {
      final account = await _googleSignIn.signIn();
      if (account == null) return false; // Cancelled.
      final tokens = await account.authentication;
      final credential = GoogleAuthProvider.credential(
        idToken: tokens.idToken,
        accessToken: tokens.accessToken,
      );
      await _auth.signInWithCredential(credential);
      return true;
    } on FirebaseAuthException catch (error) {
      _signInError = _describeAuthError(error);
      notifyListeners();
      return false;
    } on Object catch (error) {
      debugPrint('Login failed: $error');
      _signInError = '登入失敗，請稍後再試一次。';
      notifyListeners();
      return false;
    }
  }

  Future<void> logout() async {
    try {
      // Both halves: `FirebaseAuth.signOut` alone leaves the Google account
      // chosen, so the next sign-in silently picks the same one and someone
      // who wanted to switch accounts cannot. The web has no equivalent of
      // this because the popup asks every time.
      await _googleSignIn.signOut();
      await _auth.signOut();
    } on Object catch (error) {
      debugPrint('Logout failed: $error');
    }
  }

  String _describeAuthError(FirebaseAuthException error) =>
      switch (error.code) {
        'account-exists-with-different-credential' =>
          '這個 Email 已經用其他方式登入過，請改用原本的方式。',
        'network-request-failed' => '連線失敗，請檢查網路後再試一次。',
        'user-disabled' => '這個帳號已被停用。',
        _ => '登入失敗，請稍後再試一次。',
      };

  @override
  void dispose() {
    _subscriptionToIdToken?.cancel();
    apiClient.close();
    super.dispose();
  }
}
