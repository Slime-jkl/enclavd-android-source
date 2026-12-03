import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'push_registration_service.dart';
import 'push_transport.dart';

/// FCM transport - the Google Play builds' channel (AppConfig.enableFcm;
/// F-Droid never constructs this class). Requires google-services.json in
/// android/app/ (and Google Play services on the device) or [init] throws
/// and the manager falls through to Unified Push / polling.
///
/// Payload contract: the server sends DATA-only messages (no notification
/// block - the app renders its own notifications through
/// flutter_local_notifications, so the drawer-reply and tap flows stay
/// native). The data payload itself is ignored: any FCM message means
/// "something changed", and [onSync] re-checks both notification sources.
class FcmTransport implements PushTransport {
  FcmTransport({required this.registration, required this.onSync});

  static const String transportId = 'fcm';

  final PushRegistrationService registration;
  final Future<void> Function() onSync;

  String? _token;
  StreamSubscription<RemoteMessage>? _messageSub;
  StreamSubscription<RemoteMessage>? _openedSub;
  StreamSubscription<String>? _tokenSub;

  @override
  String get id => transportId;

  @override
  String get label => Platform.isIOS ? 'APNs push (via FCM)' : 'FCM push';

  /// Registers the killed-process callback; called from main() before the
  /// engine starts.
  static void bindBackgroundHandler() {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }

  @override
  Future<bool> init() async {
    // No-arg initializeApp() uses the NATIVE default options (the
    // google-services.json processed by the gradle plugin) - exactly what
    // the killed-process path needs: the native FirebaseInitProvider must
    // init the default app before any Dart runs. Throws when the file is
    // absent or the device has no Google Play services.
    await Firebase.initializeApp();
    final messaging = FirebaseMessaging.instance;
    if (Platform.isIOS) {
      // The permission prompt is a no-op after the first answer; the
      // settings screen re-reads the live status and offers Open Settings.
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      debugPrint(
          'push: iOS notification permission ${settings.authorizationStatus}');
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
      await _waitForApnsToken(messaging);
    }
    final token = await messaging.getToken();
    if (token == null || token.isEmpty) {
      throw StateError('FCM token unavailable');
    }
    _token = token;
    // Foreground messages: the live SSE path is primary; this is the
    // backup when a socket is down (shared dedupe makes it harmless).
    // (v16 API note: onMessage is a STATIC getter; onTokenRefresh below
    // is an INSTANCE getter - asymmetric, don't mix them up.)
    _messageSub =
        FirebaseMessaging.onMessage.listen((_) => unawaited(onSync()));
    _openedSub = FirebaseMessaging.onMessageOpenedApp.listen((message) {
      unawaited(onSync());
      debugPrint('push: notification opened: ${message.messageId ?? 'no-id'}');
    });
    unawaited(messaging.getInitialMessage().then((message) {
      if (message == null) return;
      unawaited(onSync());
    }).catchError((Object e) {
      debugPrint('push: initial message failed: $e');
    }));
    _tokenSub = messaging.onTokenRefresh.listen((String refreshed) {
      _token = refreshed;
      unawaited(
        registration.register(transport: transportId, token: refreshed),
      );
    });
    await registration.register(transport: transportId, token: token);
    return true;
  }

  /// FCM's iOS token is only usable once APNs has handed the device token
  /// to Firebase. On a cold install that can trail getToken() by a second
  /// or two; poll briefly instead of registering a dead token.
  Future<void> _waitForApnsToken(FirebaseMessaging messaging) async {
    for (var i = 0; i < 20; i++) {
      final apns = await messaging.getAPNSToken();
      if (apns != null && apns.isNotEmpty) return;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw StateError('APNs token unavailable');
  }

  @override
  Future<void> registerToken() async {
    final token = _token;
    if (token == null) return;
    await registration.register(transport: transportId, token: token);
  }

  /// Tears the transport down (logout path): stop listening and drop the
  /// token server-side. Best-effort - the server prunes stale tokens too.
  Future<void> dispose() async {
    await _messageSub?.cancel();
    _messageSub = null;
    await _openedSub?.cancel();
    _openedSub = null;
    await _tokenSub?.cancel();
    _tokenSub = null;
    final token = _token;
    _token = null;
    if (token != null) {
      await registration.unregister(transport: transportId, token: token);
    }
  }
}

/// firebase_messaging's killed-process entrypoint: a data message woke a
/// headless isolate (no singletons, no UI). Run the worker-style full
/// pipeline - fresh session from prefs, fresh plugin, shared dedupe. The
/// entry print makes logcat diagnosis unambiguous: its presence means the
/// message WAS delivered and the isolate ran; its absence means the OS
/// never woke the app.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  debugPrint('push: FCM bg handler fired: ${message.messageId ?? 'no-id'}');
  try {
    await syncFromPush();
  } catch (e) {
    // The polling fallback still runs; never let a push crash the isolate.
    debugPrint('push: FCM background sync failed: $e');
  }
}
