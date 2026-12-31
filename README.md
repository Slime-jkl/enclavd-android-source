# Enclavd - Personality Social Network

<img src="fastlane/metadata/android/en-US/images/featureGraphic.png">

Stop broadcasting into the void. Enclavd is a private social network built around personality. Take a test, and find people on your wavelength, and connect through a feed built around who you actually are.



**Personality Types:** Your feed is filtered by personality. 

**Quality Content:** We maintain high quality standards for content, removing spam and curating the feed.

**Clean Interface:** A clean, stripped-back design built for focus, with nothing competing for your attention.





Take the quiz. Find your matches. Build your enclave.
Download Enclavd and stop existing for the feed.

## Screenshots

<p>
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/1.png" width="32%">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/2.png" width="32%">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/3.png" width="32%">
</p>
<p>
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/4.png" width="32%">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/5.png" width="32%">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/6.png" width="32%">
</p>
<p>
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/7.png" width="32%">
</p>

## Build-time configuration (flavors)

Every flavor-level switch is a compile-time dart-define read by
`lib/config/app\_config.dart`. The GitHub workflow applies them per flavor.

|Flavor|API base|Notifications|Insecure TLS|
|-|-|-|-|
|`play`|https://enclavd.com|on|no|
|`orion`|https://enclavd.com|on|no|
|`fdroid`|https://enclavd.com|off|no|
|`dev`|https://enclavd.com|on|no|

## Building

A flavor is required on every Android build. Flutter writes the APK as
`app-<flavor>-<buildtype>.apk`, so a flavor-less `flutter run`/`flutter build`
cannot find its output, and a bare `assembleDebug` also tries to compile the
`fdroid` variant, whose firebase-free plugin registrant conflicts with the
auto-generated one.

```sh
flutter pub get
flutter analyze --fatal-infos
flutter test
flutter build apk --debug --flavor dev --dart-define=ENCLAVD\_FLAVOR=dev
```

## Running locally

```sh
flutter run --flavor dev --dart-define=ENCLAVD\_FLAVOR=dev
```

`play` works the same way (`flutter run --flavor play`; its dart-defines default
to the Play values). In Android Studio, open **Run > Edit Configurations**, pick
the Flutter configuration and set **Build flavor** to `dev` or `play` - the
Build Variants panel alone is not enough, because the Flutter plugin launches
Gradle itself.

`fdroid` is not a normal local-run flavor: CI and the F-Droid pipe build it
after `tool/strip\_firebase.py` rewrites the pubspec and lockfile.

CI (`.github/workflows/build.yml`) runs all builds. **build\_ios** produces an
unsigned IPA; **release\_ios** produces a signed App Store IPA uploaded to
TestFlight.

## iOS releases (TestFlight / App Store)

`release\_ios` builds with manual signing and uploads the IPA to App Store Connect
with the App Store Connect API, so TestFlight can process the build without a Mac
at hand. It needs these repository secrets:

|Secret|What it is|
|-|-|
|`BUILD\_CERTIFICATE\_BASE64`|base64 of a `.p12` containing an **Apple Distribution** certificate|
|`P12\_PASSWORD`|password for that `.p12`|
|`BUILD\_PROVISION\_PROFILE\_BASE64`|base64 of an **App Store** provisioning profile for `com.enclavd.app`|
|`KEYCHAIN\_PASSWORD`|any throwaway password for the temporary CI keychain|
|`APPSTORE\_ISSUER\_ID`|App Store Connect API issuer id (Users and Access > Integrations)|
|`APPSTORE\_API\_KEY\_ID`|App Store Connect API key id|
|`APPSTORE\_API\_PRIVATE\_KEY`|the `AuthKey\_XXXX.p8` contents (raw text or base64)|

The signed IPA is attached to the run as `enclavd-ios-appstore`; the unsigned
sideload build is `enclavd-ios-ipa`. The build number is the GitHub run number, so
every run produces a unique build.

## Layout

```
📂 lib/
  📄 main.dart                 App entry + service container
  📄 config/app\_config.dart    Build-time flavor/feature switches
  📁 api/                      api\_client - auth\_service - feed\_service
  📁 screens/                  Splash - login - register - feed
  📁 theme/                    Design system
  📁 widgets/                  Post Card (Feed)
📁 test/                       Unit Tests (pure Dart, headless)
📁 assets/                     Fonts, default avatar, logo
```


[![Get it on Orion Store](https://raw.githubusercontent.com/RookieEnough/Orion-Store/main/assets/orion-badge.png)](https://rookieenough.github.io/Orion-Data/app/?id=enclavd)
