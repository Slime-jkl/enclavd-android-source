/// Enclavd native app - build-time configuration.
///
/// Everything here is resolved at compile time via --dart-define, so each
/// release flavor gets exactly the config it needs (play vs orion vs f-droid
/// vs dev; see .github/workflows/build.yml). Defaults are the Play Store
/// values, so a bare build always produces a sane build.
library;

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;

class AppConfig {
  AppConfig._();

  /// 'play' = Google Play release; 'orion' = Play clone for the Orion
  /// Store; 'fdroid' = no Play-bound features;
  /// 'dev' = insecure TLS allowed, dev URL.
  static const String flavor = String.fromEnvironment(
    'ENCLAVD_FLAVOR',
    defaultValue: 'play',
  );

  static bool get isFdroid => flavor == 'fdroid';
  static bool get isDev => flavor == 'dev';

  /// Production API root; override for dev via
  /// --dart-define=ENCLAVD_API_BASE_URL=https://localhost
  static const String apiBaseUrl = String.fromEnvironment(
    'ENCLAVD_API_BASE_URL',
    // The web build talks to its own origin (the site, or a local proxy in
    // front of it): same-origin requests let the browser send the HttpOnly
    // session cookie. Native builds keep the absolute production URL.
    defaultValue: kIsWeb ? '' : 'https://enclavd.com',
  );

  /// Sent on EVERY request. The server agent-binds each login session to
  /// this exact UA string; a mismatch on any later request invalidates the
  /// session. NEVER change it between app versions, or every installed
  /// client gets logged out. One string for all platforms on purpose.
  static const String userAgent = String.fromEnvironment(
    'ENCLAVD_USER_AGENT',
    defaultValue: 'EnclavdNative/2.1.2',
  );

  /// Allow self-signed TLS (dev stack runs https on a self-signed cert);
  /// never passed for the play/fdroid flavors.
  static const bool allowInsecureTls = bool.fromEnvironment(
    'ENCLAVD_ALLOW_INSECURE_TLS',
    defaultValue: false,
  );

  /// Global switches so a flavor can drop whole feature areas without code
  /// changes. Notifications are GMS-free (live SSE/WS + WorkManager
  /// polling + Unified Push); only FCM is Play-bound.
  static const bool enableNotifications = bool.fromEnvironment(
    'ENCLAVD_FEATURE_NOTIFICATIONS',
    defaultValue: true,
  );

  /// Whether this build MAY use FCM. F-Droid never touches GMS: it skips
  /// FCM entirely and uses Unified Push (when a distributor is installed)
  /// or the 15-minute polling fallback; play/dev try FCM first.
  static const bool enableFcm = flavor != 'fdroid';

  static const bool enableChat = bool.fromEnvironment(
    'ENCLAVD_FEATURE_CHAT',
    defaultValue: true,
  );

  static const bool enableSearch = bool.fromEnvironment(
    'ENCLAVD_FEATURE_SEARCH',
    defaultValue: true,
  );

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 20);
  // Requests that carry a body (a baked post image is a few hundred KB
  // base64) need more room than a GET before the attempt is called dead.
  static const Duration uploadTimeout = Duration(seconds: 90);
  static const int httpClientRetries = 2; // transient network failures

  /// Version reported with analytics events (keep in step with pubspec.yaml).
  static const String appVersion = '2.5.1';

  /// Explicit platform name reported with every analytics event, so
  /// android / ios / windows / linux / macos / web are distinguishable from
  /// the store flavor (play / fdroid / dev). Override with
  /// --dart-define=ENCLAVD_PLATFORM=... when a build targets a custom shell.
  static String get platformName {
    const override = String.fromEnvironment('ENCLAVD_PLATFORM');
    if (override.isNotEmpty) return override;
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.windows:
        return 'windows';
      case TargetPlatform.linux:
        return 'linux';
      case TargetPlatform.macOS:
        return 'macos';
      case TargetPlatform.fuchsia:
        return 'fuchsia';
    }
  }

  /// The analytics site the app events belong to (the site's data-domain).
  static const String analyticsDomain = 'enclavd.com';

  /// Batched analytics ingress: our own api/v1/app_events endpoint stores
  /// events in the app-analytics tables (visible in Admin → App Analytics).
  /// The app queues events locally and uploads them in batches on its own
  /// schedule, so this endpoint sees one request per minute per device, not
  /// one per event.
  static const String appEventsEndpoint =
      'https://enclavd.com/api/v1/app_events';

  /// How often a device uploads queued analytics while it has events.
  /// Requests are jittered and backed off on failure; leaving the app also
  /// triggers a flush.
  static const Duration analyticsFlushInterval = Duration(seconds: 60);

  static const int feedPageSize = 10; // matches api/v1 default limit range
  static const int feedFetchBeyond = 2; // pages fetched ahead of the fold

  /// The login page's hidden token field name (server contract, auth.php).
  static const String loginTokenField = 'login_token';

  /// HTTP header names used by the API layer.
  static const String hdrCsrf = 'X-CSRF-Token';
  static const String hdrCookie = 'Cookie';
  static const String hdrDeviceId = 'X-Device-Id';
  static const String hdrUserAgent = 'User-Agent';

  /// Redirect limit for the login/register POST flows (server 302s to
  /// /feed or back to /login|/register with a session flash message).
  static const int maxRedirects = 5;
}
