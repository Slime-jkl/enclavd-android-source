import 'dart:async';
// ignore: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;

import 'web_http_stub.dart';
export 'web_http_stub.dart' show WebReply;

/// Browser transport. Cookies are handled by the browser: every request is
/// same-origin (the web build is served from the API host or a proxy in front
/// of it), so `withCredentials` sends the HttpOnly session cookie and lets
/// Set-Cookie take effect without exposing values to Dart.
///
/// The XHR is driven manually instead of via `HttpRequest.request`: its
/// wrapper surfaced 401 responses as a generic transport error, while the
/// raw XHR load event carries the real status.
Future<WebReply> webHttpRequest({
  required String method,
  required Uri url,
  Map<String, String> headers = const <String, String>{},
  Object? body,
  Duration? timeout,
}) {
  final xhr = html.HttpRequest();
  final completer = Completer<WebReply>();
  xhr.open(method, url.toString());
  xhr.withCredentials = true;
  xhr.responseType = 'text';
  headers.forEach(xhr.setRequestHeader);
  xhr.onLoad.listen((_) {
    if (completer.isCompleted) return;
    completer.complete(WebReply(
      status: xhr.status ?? 0,
      body: xhr.responseText ?? '',
      finalUrl: xhr.responseUrl ?? url.toString(),
    ));
  });
  xhr.onError.listen((_) {
    if (!completer.isCompleted) {
      completer.completeError(StateError('Network request failed: $url'));
    }
  });
  xhr.onTimeout.listen((_) {
    if (!completer.isCompleted) {
      completer.completeError(TimeoutException('Request timed out: $url'));
    }
  });
  xhr.onAbort.listen((_) {
    if (!completer.isCompleted) {
      completer.completeError(StateError('Request aborted: $url'));
    }
  });
  xhr.send(body);
  final future = completer.future;
  return timeout == null ? future : future.timeout(timeout);
}
