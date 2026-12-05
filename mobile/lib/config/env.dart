/// Build-time configuration, all of it from `--dart-define`.
///
/// The mirror of `webapp/.env` + `next build` inlining it: these are
/// compile-time constants, so changing one needs a rebuild, not a restart.
/// `String.fromEnvironment` is `const`, which is what lets the values be
/// tree-shaken and what makes a missing one a visible default rather than a
/// null check at every use.
///
/// Pass them on the command line, or keep them in a launch config:
///
///     flutter run \
///       --dart-define=API_BASE_URL=https://learnforgood.celestialstudio.net \
///       --dart-define=BETA_MODE=false \
///       --dart-define=FIREBASE_API_KEY=... \
///       --dart-define=FIREBASE_APP_ID=... \
///       --dart-define=FIREBASE_PROJECT_ID=... \
///       --dart-define=FIREBASE_MESSAGING_SENDER_ID=... \
///       --dart-define=FIREBASE_AUTH_DOMAIN=... \
///       --dart-define=FIREBASE_STORAGE_BUCKET=... \
///       --dart-define=GOOGLE_SIGN_IN_SERVER_CLIENT_ID=...
///
/// `mobile/README.md` lists where each value comes from and which of them
/// also need something done in the Firebase console.
class Env {
  const Env._();

  /// Where the API and the public assets live.
  ///
  /// The webapp has no equivalent: it is served from the same origin as the
  /// API and calls `/api/...` relative, so the host is never written in its
  /// application code (`app/layout.tsx` states it once, for Open Graph tags
  /// that must be absolute). An app off the web has to be told, so this is
  /// that one place -- and it is also the origin the guardian artwork and
  /// the other shared images are fetched from, so a build pointed at a test
  /// stack gets that stack's pictures too.
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://learnforgood.celestialstudio.net',
  );

  /// Beta mode: the paid features are open to everyone, nothing is for sale,
  /// and practice is closed to all but the invite list.
  ///
  /// The twin of `NEXT_PUBLIC_BETA_MODE`, and it has the same safe
  /// direction: anything that is not exactly `'true'` is off, so a missing
  /// or misspelled define leaves the paywall standing rather than opening
  /// it. See `lib/core/beta.dart` for what each of the three gates reads.
  ///
  /// It has a backend twin as well, `BETA_MODE` in the API Lambda, set in
  /// CloudFormation. The two are meant to move together; AGENTS.md records
  /// what each disagreement looks like.
  static const bool betaMode = String.fromEnvironment('BETA_MODE') == 'true';

  // Firebase. The same project as the webapp -- the account key is
  // `user.email`, so a second project would be a second set of users.
  static const String firebaseApiKey = String.fromEnvironment(
    'FIREBASE_API_KEY',
  );
  static const String firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
  static const String firebaseProjectId = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
  );
  static const String firebaseMessagingSenderId = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
  );
  static const String firebaseAuthDomain = String.fromEnvironment(
    'FIREBASE_AUTH_DOMAIN',
  );
  static const String firebaseStorageBucket = String.fromEnvironment(
    'FIREBASE_STORAGE_BUCKET',
  );

  /// The **web** OAuth client id of the Firebase project.
  ///
  /// Counter-intuitive but correct: `google_sign_in` wants the web client id
  /// as its `serverClientId` on Android, because that is the audience of the
  /// ID token Firebase will verify. The Android client id is matched by
  /// package name and SHA-1 instead and is never named in code.
  static const String googleSignInServerClientId = String.fromEnvironment(
    'GOOGLE_SIGN_IN_SERVER_CLIENT_ID',
  );

  /// Whether enough was passed to talk to Firebase at all.
  ///
  /// A debug build started with no defines is a normal state -- `flutter
  /// run` with no arguments -- and the app says so on the sign-in screen
  /// rather than crashing inside `Firebase.initializeApp`, which fails with
  /// a platform exception that names none of this.
  static bool get hasFirebaseConfig =>
      firebaseApiKey.isNotEmpty &&
      firebaseAppId.isNotEmpty &&
      firebaseProjectId.isNotEmpty;

  /// A public asset of the webapp, as an absolute URL.
  ///
  /// The guardian artwork and the shared images are **not bundled**. They
  /// are the webapp's own assets under `webapp/public/`, already on
  /// CloudFront, and AGENTS.md's image policy says what a second copy of
  /// them would cost: 80 `.webp` files in the repo that nothing keeps in
  /// step with the originals, and a species whose picture is right on the
  /// web and stale in the app. Fetched over the network and cached by
  /// Flutter's image cache instead.
  static Uri asset(String path) =>
      Uri.parse('$apiBaseUrl${path.startsWith('/') ? path : '/$path'}');
}
