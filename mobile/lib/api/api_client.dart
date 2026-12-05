import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/env.dart';
import 'api_error.dart';
import 'generated/contract.dart';

/// Where the Firebase ID token comes from, without this file importing
/// Firebase.
///
/// The webapp reads `sessionStorage`, which the API layer can touch because
/// the browser has one. Here the token lives on the auth controller, and a
/// callback keeps the dependency pointing one way: `AuthController` knows
/// about the API, the API does not know about Firebase. It also keeps
/// `ApiClient` testable with a string.
typedef TokenProvider = Future<String?> Function({bool forceRefresh});

/// The one place a request is built.
///
/// A port of `webapp/lib/api.ts`, including the parts that look incidental:
///
///  * the raw Firebase ID token as `Authorization`, with **no `Bearer `
///    prefix** -- `requireUser.ts` and `adminAuth.ts` both read the header
///    value directly, so a prefix is a 401;
///  * `NO_AUTH` rather than an absent header when there is no token, which
///    is what the open endpoints are used to seeing;
///  * one retry with a force-refreshed token on a 401, because an ID token
///    lives an hour and an app can sit in the background far longer than
///    that -- on a phone this is the normal path, not the rare one;
///  * `x-api-version`, so `requestLogger.ts` can tie a user's report to a
///    build.
class ApiClient {
  ApiClient({
    required TokenProvider tokenProvider,
    http.Client? httpClient,
    String? baseUrl,
    this.timeout = const Duration(seconds: 30),
  }) : _tokenProvider = tokenProvider,
       _http = httpClient ?? http.Client(),
       _baseUrl = baseUrl ?? Env.apiBaseUrl;

  final TokenProvider _tokenProvider;
  final http.Client _http;
  final String _baseUrl;

  /// Long enough for a cold Lambda, short enough that a phone on a dead
  /// connection says so rather than spinning. The webapp has no equivalent
  /// because a browser imposes its own.
  final Duration timeout;

  /// How many items a paginated listing asks for, matching `LIMIT` in
  /// `webapp/lib/api.ts`.
  static const int limit = 20;

  void close() => _http.close();

  /// Interpolates a path parameter. Called from the generated client.
  String segment(Object value) => Uri.encodeComponent('$value');

  /// Performs the request and returns the decoded JSON body.
  ///
  /// Returns null for a 204, which the generated methods for void
  /// operations ignore.
  Future<dynamic> send(
    String method,
    String path, {
    Map<String, Object?>? query,
    Object? body,
  }) async {
    final uri = _uri(path, query);
    final token = await _tokenProvider(forceRefresh: false);

    var response = await _perform(method, uri, token, body);

    // A 401 with a token we already had is the expired-token case. Refresh
    // once and retry; a second 401 is a real refusal and is reported.
    if (response.statusCode == 401 && token != null) {
      final refreshed = await _tokenProvider(forceRefresh: true);
      if (refreshed != null && refreshed != token) {
        response = await _perform(method, uri, refreshed, body);
      }
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = _readError(response);
      throw ApiError(
        response.statusCode,
        uri.toString(),
        code: error?.code,
        serverMessage: error?.message,
      );
    }

    if (response.statusCode == 204 || response.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<http.Response> _perform(
    String method,
    Uri uri,
    String? token,
    Object? body,
  ) async {
    final request = http.Request(method, uri)
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        // The raw token, matching the backend's convention. `NO_AUTH` is
        // the webapp's own placeholder for "signed out".
        'Authorization': token ?? 'NO_AUTH',
        'x-api-version': kAppVersion,
      });
    if (body != null) request.body = jsonEncode(body);

    try {
      final streamed = await _http.send(request).timeout(timeout);
      return http.Response.fromStream(streamed);
    } on Object catch (e) {
      if (e is ApiError) rethrow;
      throw ApiNetworkError(uri.toString(), e);
    }
  }

  Uri _uri(String path, Map<String, Object?>? query) {
    final base = Uri.parse('$_baseUrl$path');
    if (query == null || query.isEmpty) return base;
    // Undefined entries are dropped rather than sent empty, the way
    // `buildUrl` in the webapp does it: `examIds=` and no `examIds` at all
    // are different requests to the backend's validators.
    final params = <String, String>{};
    for (final entry in query.entries) {
      final value = entry.value;
      if (value == null) continue;
      params[entry.key] = '$value';
    }
    return params.isEmpty ? base : base.replace(queryParameters: params);
  }

  _ServerError? _readError(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      return _ServerError(
        code: decoded['code'] is String ? decoded['code'] as String : null,
        message: decoded['message'] is String
            ? decoded['message'] as String
            : null,
      );
    } on Object {
      // Deliberately swallowed: see the `code` field on ApiError.
      return null;
    }
  }
}

class _ServerError {
  _ServerError({this.code, this.message});
  final String? code;
  final String? message;
}
