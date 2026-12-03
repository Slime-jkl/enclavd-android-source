# iOS push setup

The Flutter side now registers an iOS device through FCM and stores
`platform = 'ios'` in `push_tokens`. APNs delivery is done by FCM, so the
backend keeps using the existing FCM service account and only differs in the
`apns` payload block.

Bundle ID: `com.enclavd.app`
Apple Team ID: `J9U9YXJ466`

## 1. Apple Developer portal

1. Open **Certificates, Identifiers & Profiles → Identifiers → App IDs** and
   edit `com.enclavd.app`.
2. Enable **Push Notifications**.
3. Open **Keys → +**, enable **Apple Push Notifications service (APNs)**,
   download the `.p8` file once and note the **Key ID**. This is the key
   Firebase uses; it is not committed to the repo.
4. Regenerate the App Store provisioning profile for `com.enclavd.app` after
   enabling Push Notifications, then install it on the build machine.

## 2. Firebase console

Use the same Firebase project as Android.

1. **Project settings → General → Your apps → Add app → iOS**, bundle ID
   `com.enclavd.app`.
2. Download `GoogleService-Info.plist`.
3. **Project settings → Cloud Messaging → Apple app configuration**, upload
   the APNs `.p8` key with its Key ID and Team ID.
4. Make sure the Firebase project still has the Android app used by Play.

No server key is needed; the backend already has `FCM_SERVICE_ACCOUNT_B64`
and `FCM_PROJECT_ID`.

## 3. Files in this repo

Place the downloaded file at:

```
ios/Runner/GoogleService-Info.plist
```

The `Copy GoogleService-Info.plist` build phase copies it into the app bundle
when present, and prints a warning (without failing the build) when absent.
Do not add it to the Xcode Resources group as well; the build phase owns it.

The following are already committed and must stay:

- `ios/Runner/Runner.entitlements` — `aps-environment`
- `ios/Runner/Info.plist` — `remote-notification` background mode
- `ios/Runner/AppDelegate.swift` — Firebase/APNs registration, guarded so a
  missing plist cannot crash the app
- `ios/Runner.xcodeproj/project.pbxproj` — entitlements, push/background
  capabilities and the plist copy phase

If CI builds the iOS app, either commit the plist or decode it from a secret
before the build, for example:

```yaml
- name: Install Firebase iOS config
  env:
    GOOGLE_SERVICE_INFO_PLIST_B64: ${{ secrets.GOOGLE_SERVICE_INFO_PLIST_B64 }}
  run: |
    printf '%s' "$GOOGLE_SERVICE_INFO_PLIST_B64" | base64 -d > ios/Runner/GoogleService-Info.plist
```

## 4. Server files

Deploy these changes to production:

- `services/webserver/public_html/config/push.php`
- `services/webserver/public_html/api/v1/push.php`
The `push_tokens` table needs no migration. Its existing `platform` column is
`VARCHAR(32)` and accepts `ios`.

## 5. Build and test

On a Mac with Xcode:

```sh
flutter pub get
cd ios && pod install && cd ..
flutter build ios --release
```

Test on a real device, not only the simulator:

1. Install the build and accept the notification prompt.
2. Confirm a row appears in `push_tokens` with `transport = 'fcm'` and
   `platform = 'ios'`.
3. Trigger any action that calls `push_send_sync()` for that user.
4. Confirm the device receives the background sync and renders the local
   notification.

APNs background pushes (`content-available: 1`, priority 5) are best-effort.
If iOS throttles them, the app still fetches on next foreground/periodic
refresh; for a guaranteed visible alert the server would need an alert
payload, which is intentionally not used for this sync signal.

## 6. F-Droid and Play

F-Droid still runs `tool/strip_firebase.py` before `pub get`, which removes
the Firebase packages and points `transport_selector.dart` at
`fcm_transport_stub.dart`. Play and dev builds keep the real FCM transport.
No iOS files are used by Android builds.
