/// Transport seam for the Flutter web build.
///
/// The native client uses `dart:io HttpClient`, which does not exist on the
/// web. This stub is replaced by `web_http_html.dart` when compiling for the
/// browser; keeping the signature here lets the IO build stay untouched.
class WebReply {
  const WebReply({required this.status, required this.body, required this.finalUrl});

  final int status;
  final String body;

  /// URL after the browser followed redirects (`XMLHttpRequest.responseURL`).
  final String finalUrl;
}

Future<WebReply> webHttpRequest({
  required String method,
  required Uri url,
  Map<String, String> headers = const <String, String>{},
  Object? body,
  Duration? timeout,
}) {
  throw UnsupportedError('No web HTTP transport on this platform');
}
