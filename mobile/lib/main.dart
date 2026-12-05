import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'config/env.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // The header is the deep canopy green and the content under it is cream,
  // so the status-bar icons have to be light and the navigation-bar icons
  // dark. Set here rather than per screen because the header is on every
  // screen.
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFF688A77),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  // Firebase comes from `--dart-define`, not from a `google-services.json` /
  // `GoogleService-Info.plist` in the repo. Those files are per-environment
  // and the Android one is where a project's config normally ends up
  // committed; keeping the values in defines means a build can be pointed
  // at the test project without a file swap, and it is the same shape as
  // the webapp's `NEXT_PUBLIC_FIREBASE_*`.
  //
  // A build with no defines is a normal state -- a plain `flutter run` --
  // and it must not crash: everything but signing in works against the
  // open endpoints, and the sign-in card says what is missing. See
  // `Env.hasFirebaseConfig`.
  if (Env.hasFirebaseConfig) {
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: Env.firebaseApiKey,
        appId: Env.firebaseAppId,
        projectId: Env.firebaseProjectId,
        messagingSenderId: Env.firebaseMessagingSenderId,
        authDomain: Env.firebaseAuthDomain,
        storageBucket: Env.firebaseStorageBucket,
      ),
    );
  }

  runApp(const CastorApp());
}
