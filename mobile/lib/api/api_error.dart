/// A failed API call, carrying the status and the backend's error `code`.
///
/// The port of `ApiError` in `webapp/lib/api.ts`, and it exists for the same
/// reason: the backend answers every thrown error with
/// `{status, name, message, code}`, and `code` is the only thing separating
/// an overloaded AI provider from a malformed AI reply -- both of which
/// arrive as a bare 502. Three screens branch on it by name
/// (`BETA_ACCESS_REQUIRED`, `SUBSCRIPTION_REQUIRED`, `INSUFFICIENT_POINTS`),
/// so losing it would turn a specific message into "something went wrong".
class ApiError implements Exception {
  ApiError(this.status, this.url, {this.code, this.serverMessage});

  final int status;
  final String url;

  /// The backend's own error code, when the body carried one.
  ///
  /// Null is normal rather than exceptional: CloudFront and API Gateway can
  /// answer with HTML before the Lambda is ever reached, and a client that
  /// crashed while reading an error body would be worse than one that lost
  /// the code.
  final String? code;

  /// The backend's `message`, for a screen that shows the server's words.
  final String? serverMessage;

  /// Kept in the `API <status>: <url>` shape the webapp uses, because a
  /// couple of screens render it verbatim.
  @override
  String toString() => 'API $status: $url';
}

/// The request never reached a status -- no network, DNS, TLS, a timeout.
///
/// Separate from [ApiError] because the two deserve different words on
/// screen: one is "the server said no", the other is "we could not ask".
/// A phone changes network far more often than a browser tab does, so this
/// is the common failure here and not the rare one.
class ApiNetworkError implements Exception {
  ApiNetworkError(this.url, this.cause);

  final String url;
  final Object cause;

  @override
  String toString() => 'Network error for $url: $cause';
}
