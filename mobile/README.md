# castor_mobile

The iOS and Android app for 學益 Learn for Good: a Flutter port of
`webapp`'s pages, against the same API.

Every non-admin screen of the webapp is here, at the same path, with the
same forest theme. The admin pages are deliberately absent -- they have no
counterpart in this app, and `lib/routes.dart` says so.

| Screen | Route | Ported from |
| --- | --- | --- |
| 首頁 | `/` | `app/page.tsx`, `app/HomeClient.tsx` |
| 智慧練習 | `/adaptive` | `app/adaptive/AdaptiveClient.tsx` |
| 作答記錄 (歷史紀錄 + 錯題本) | `/reply` | `app/reply/*` |
| 學習分析 | `/analysis` | `app/analysis/AnalysisClient.tsx` |
| 精靈養成 | `/box` | `app/box/BoxClient.tsx`, `SupportNote.tsx` |
| 公益支持 | `/box/donation` | `app/box/DonationFlow.tsx` |
| 會員中心 | `/user` | `app/user/UserClient.tsx` |
| 積分明細 | `/user/wallet` | `app/user/wallet/WalletClient.tsx` |
| 訂閱方案 | `/subscription` | `app/subscription/*` |
| 付款結果 | `/subscription/result` | `app/subscription/result/*` |
| 公開捐款紀錄 | `/impact` | `app/impact/*` |
| 聯絡我們／服務條款／隱私權政策 | `/contact`, `/terms`, `/privacy` | `app/contact`, `app/terms`, `app/privacy` |
| 付款 (WebView) | `/subscription/checkout` | **no web counterpart** -- see below |

`/subscription/checkout` is the one screen with nothing to port. On the web,
starting a purchase submits a hidden form and the browser leaves the site
for ECPay's own page. An app has no browser to hand over, and neither
`url_launcher` (cannot POST) nor a `fetch` (the cardholder must type their
card on ECPay's domain) will do -- so the signed form is posted inside a
WebView at that path. `lib/pages/checkout_page.dart` explains it at length.

## What's here

```
mobile/
  lib/
    main.dart                 # Firebase init from --dart-define, then CastorApp
    app.dart                  # MaterialApp.router + the route table
    routes.dart               # the webapp's own paths, spelled identically
    config/env.dart           # every build-time value, all --dart-define
    api/
      generated/              # GENERATED from backend_new/openapi.json
        api.dart              #   120 operations
        models.dart           #   123 response models
        contract.dart         #   kAppVersion, the document's version
      api_client.dart         # auth header, one 401 retry, error mapping
      api_error.dart          # ApiError (status + backend `code`), ApiNetworkError
      requests.dart           # request bodies and query strings -- HAND-WRITTEN
    auth/auth_controller.dart # Firebase Auth + Google Sign-In + POST /user/sync
    core/                     # the ports of webapp/lib/*.ts
    pages/                    # one file per screen
    widgets/                  # the shared UI, ported from components/
    theme/                    # tokens.dart (globals.css) + app_theme.dart
  test/                       # the ports of webapp/lib/*.test.ts, plus two of our own
  tool/openapi_gen.dart       # the generator; `dart run tool/openapi_gen.dart`
  android/ ios/               # generated scaffolding, committed -- see below
```

Three conventions worth knowing before reading the code:

* **The API types are generated, not written.** `tool/openapi_gen.dart`
  reads `backend_new/openapi.json` and writes `lib/api/generated/`. Do not
  edit those three files; change the backend's schema and regenerate.
* **Request bodies and query strings are not generated**, because the
  document does not describe them -- see the gap below. They are all in
  `lib/api/requests.dart`, in one file, so they can be read beside
  `backend_new/src/routes/*.ts` in a single sitting.
* **The images are the webapp's, fetched from its origin.** Nothing under
  `webapp/public/` is copied here; `Env.asset` resolves the same public
  paths, so a build pointed at a test stack gets that stack's pictures.
  AGENTS.md's image policy is what decides that.

## The one gap in the generated client

`backend_new/openapi.json` describes **responses only**. The routes validate
input with `@hono/zod-validator`, which the document's generator on that
side cannot read, so no `requestBody` and no query parameters reach it.

That means every request shape in this app is a hand-written copy of a
backend validator: `lib/api/requests.dart`. `webapp/types/api.ts` says the
same of its own two. Closing it means moving the backend's validator call
sites onto `hono-openapi`'s own `validator`, which also changes the 400 body
an invalid request gets -- a backend decision, not a mobile one.

Until then: **when you change a route's validator, change
`lib/api/requests.dart` in the same commit.** The failure is silent in one
direction -- an unknown query parameter is dropped rather than refused, so a
renamed filter returns unfiltered results instead of an error.

## Configuration

Everything is `--dart-define`, the mirror of `webapp/.env` and `next build`
inlining it. They are compile-time constants, so changing one needs a
rebuild rather than a restart.

| Define | Where the value comes from | Needed for |
| --- | --- | --- |
| `API_BASE_URL` | the stack's CloudFront domain, e.g. `https://learnforgood.celestialstudio.net` | everything; defaults to production |
| `BETA_MODE` | must match the API Lambda's `BETA_MODE` | the paywall and the practice whitelist |
| `FIREBASE_API_KEY` | Firebase console → Project settings → General → your web app → `apiKey` | signing in |
| `FIREBASE_APP_ID` | same panel → `appId` | signing in |
| `FIREBASE_PROJECT_ID` | same panel → `projectId` | signing in |
| `FIREBASE_MESSAGING_SENDER_ID` | same panel → `messagingSenderId` | signing in |
| `FIREBASE_AUTH_DOMAIN` | same panel → `authDomain` | signing in |
| `FIREBASE_STORAGE_BUCKET` | same panel → `storageBucket` | signing in |
| `GOOGLE_SIGN_IN_SERVER_CLIENT_ID` | the **web** OAuth client id (Google Cloud console → Credentials, the one Firebase created for the web app) | Google Sign-In on Android |

The same Firebase project as the webapp, always: the account key is
`user.email`, so a second project would be a second set of users.

`GOOGLE_SIGN_IN_SERVER_CLIENT_ID` being the *web* client id is
counter-intuitive and correct. `google_sign_in` sends it as `serverClientId`
because that is the audience of the ID token Firebase verifies; the Android
OAuth client is matched by package name and SHA-1 instead, and is never
named in code.

A build with **no defines at all** is a normal state -- a plain
`flutter run`. Everything that reads an open endpoint works, and the
sign-in card says what is missing rather than crashing inside
`Firebase.initializeApp` (`Env.hasFirebaseConfig`).

### What has to be done in the consoles

Three things live outside this repo and no `--dart-define` can replace them:

1. **Android: register the signing SHA-1.** Firebase console → Project
   settings → your Android app → Add fingerprint. The debug keystore's
   SHA-1 comes from
   `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android`,
   and the release keystore's from whatever key signs the store build.
   Without it Google Sign-In fails on Android with a bare
   `ApiException: 10`.
2. **iOS: add the reversed client id as a URL scheme.** Take
   `REVERSED_CLIENT_ID` from the project's `GoogleService-Info.plist` (or
   reverse the iOS OAuth client id yourself) and add to
   `ios/Runner/Info.plist`:
   ```xml
   <key>CFBundleURLTypes</key>
   <array>
     <dict>
       <key>CFBundleURLSchemes</key>
       <array><string>com.googleusercontent.apps.YOUR-IOS-CLIENT-ID</string></array>
     </dict>
   </array>
   ```
   It is **not committed**, because it is per-project and this repo holds no
   project's identifiers. Without it the Google sign-in sheet opens and
   never returns.
3. **Authorise the domain** the API serves from, if it is new: Firebase
   console → Authentication → Settings → Authorized domains.

### Running and building

```sh
cd mobile
flutter pub get

flutter run \
  --dart-define=API_BASE_URL=https://learnforgood.celestialstudio.net \
  --dart-define=BETA_MODE=true \
  --dart-define=FIREBASE_API_KEY=... \
  --dart-define=FIREBASE_APP_ID=... \
  --dart-define=FIREBASE_PROJECT_ID=... \
  --dart-define=FIREBASE_MESSAGING_SENDER_ID=... \
  --dart-define=FIREBASE_AUTH_DOMAIN=... \
  --dart-define=FIREBASE_STORAGE_BUCKET=... \
  --dart-define=GOOGLE_SIGN_IN_SERVER_CLIENT_ID=...
```

`flutter build apk`, `flutter build appbundle` and `flutter build ipa` take
the same defines. A build without them points at production with sign-in
disabled, which is not what you want in a store build -- so keep the list in
a launch config or a shell script rather than typing it.

There is no `.env` file for these and there should not be one: a file of
defines in the repo is how a key for the wrong project gets committed.

## Checks

```sh
dart run tool/openapi_gen.dart      # regenerate the client from the backend's document
dart format --output=none --set-exit-if-changed lib test
dart analyze                        # or flutter analyze
flutter test
flutter test --dart-define=BETA_MODE=true
```

The last line is not redundant. `BETA_MODE` is a compile-time constant, so a
test cannot flip it the way the webapp's suite reassigns `process.env` --
`test/beta_test.dart` therefore asserts the behaviour of whichever side the
build is on, and both sides have to pass. Everything else is independent of
it.

`test/` holds the ports of `webapp/lib/*.test.ts` for the logic both halves
share (scoring, the invest arithmetic, the beta gates, the subscription
state machine, the answer and blank formatting, the category grouping) plus
two suites with no web counterpart:

* `test/contract_test.dart` -- that `pubspec.yaml`'s `version:` and the
  generated `kAppVersion` agree. The version is sent as `x-api-version` on
  every request and written into every backend log line, so a drift would
  otherwise show up as a wrong build id in the logs rather than as a
  failure.
* `test/practice_draft_test.dart` -- that an in-progress practice set
  survives a round trip through storage, and that a damaged or outdated
  draft is refused rather than thrown from inside a build method.

## `android/` and `ios/`

Generated with `flutter create --platforms=android,ios .` and **committed**,
not gitignored. `flutter create` is a one-time scaffold, not a build step:
unlike `.dart_tool/` and `build/`, these become hand-maintained project
files the moment a plugin with native code, a permission, an icon or a
signing config arrives -- and there is no command that regenerates those
customisations. `android/.gitignore` and `ios/.gitignore`, also generated,
already exclude the derivable parts (`local.properties`, the Gradle wrapper
jar, `Pods/`, `DerivedData/`).

Two things in there are *not* as generated, and both are deliberate:

* `android/app/src/main/AndroidManifest.xml` declares
  `android.permission.INTERNET`. The generated debug and profile manifests
  declare it for the Flutter tool's own connection; without it in the main
  manifest a release build ships unable to reach the API.
* `android/app/build.gradle.kts` still signs the release build with the
  debug keys -- the `TODO` that `flutter create` leaves. A store build needs
  a real signing config, and the keystore must not be committed.

`minSdk` is left as `flutter.minSdkVersion`, which is 24 in the Flutter
version this was built with. `firebase_auth` needs 23, so there is nothing
to pin; pinning a number here would only freeze it below a future default.

## Deliberate differences from the webapp

Each of these is a place where copying the web exactly would have been
wrong on a phone. They are written up where they live; this is the index.

* **A header with a menu, not a bottom navigation bar.** The webapp's own
  mobile layout is a header with a menu icon, and the four destinations are
  not peers -- 智慧練習 is where the time goes. `lib/widgets/app_shell.dart`.
* **The practice draft outlives the process.** The web keeps its draft in
  `sessionStorage`, where a closed tab is a finished session. A phone has no
  equivalent: the OS kills a backgrounded app to reclaim memory, with no
  user intent behind it. `lib/core/practice_draft.dart`.
* **No question-number sheet on the practice screen.** The web needs a
  trigger-and-panel on narrow screens because its strip is sized for a
  desktop row; ten is the largest set a draw can ask for, so the strip fits
  a phone. `lib/pages/adaptive_page.dart`.
* **No confetti.** A phone has a better way to say 「something happened」:
  the level-up dialog gives a short haptic and the artwork changing is the
  reward. `lib/pages/box_page.dart`.
* **The legal pages are native screens, not a WebView**, and the privacy
  policy's storage clause is this app's, not the web's: a keychain entry for
  the sign-in credential and a preferences file for the practice draft, with
  no cookies to describe. `lib/pages/legal_pages.dart`.
* **Light theme only**, deliberately: the web has no dark theme, and the
  cream and deep-teal pairing *is* the design. A generated dark scheme would
  be a second, unreviewed look. `lib/app.dart`.

## First-time toolchain setup

Only needed on a fresh machine.

1. **Install Flutter** -- https://docs.flutter.dev/get-started/install, or
   `scoop install flutter` / `choco install flutter` on Windows,
   `brew install --cask flutter` on macOS. Open a new terminal and check
   `flutter --version`.
2. **`flutter doctor`** and fix every red `[✗]`.
   * Android: install Android Studio, run it once so it downloads the SDK,
     then `flutter doctor --android-licenses` and accept all.
   * iOS: macOS and Xcode only. There is no iOS simulator on Windows; you
     can develop and test everything on Android, but an iOS build needs a
     Mac.
3. **A device**: Android Studio → More Actions → Virtual Device Manager to
   create an emulator, or a phone with Developer Options and USB debugging
   on. `flutter devices` lists what is available, `flutter run -d <id>`
   picks one. While it runs: `r` hot reload, `R` hot restart, `q` quit.
