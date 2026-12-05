import 'dart:io';

import 'package:castor_mobile/api/generated/contract.dart';
import 'package:flutter_test/flutter_test.dart';

/// The one thing the generated client cannot check for itself.
///
/// [kAppVersion] is generated from the monorepo root's `package.json`, and
/// `pubspec.yaml` carries its own `version:` because the app stores need
/// one. Nothing keeps those two in step, so this does: the version is sent
/// as `x-api-version` on every request and written into every backend log
/// line, which is how a user's report gets tied to a build. A drift would
/// otherwise be a wrong version in the logs rather than a failure.
void main() {
  test('pubspec version matches the generated kAppVersion', () {
    // Read as text rather than with a YAML parser: one line is wanted, and
    // a parser would be a dependency for the test tree alone.
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*(\d+\.\d+\.\d+)',
      multiLine: true,
    ).firstMatch(pubspec);

    expect(match, isNotNull, reason: 'pubspec.yaml has no version: line');
    expect(
      match!.group(1),
      kAppVersion,
      reason:
          'pubspec.yaml version and the generated kAppVersion disagree. '
          'Both come from the release version: regenerate with '
          '`dart run tool/openapi_gen.dart` and update pubspec.yaml.',
    );
  });

  test('the generator recorded which document this client came from', () {
    // A client generated from a document with no version would make a
    // backend log line unattributable to an API build.
    expect(kOpenApiDocVersion, isNotEmpty);
    expect(kOpenApiDocTitle, isNotEmpty);
  });
}
