import Flutter
import UIKit
import FirebaseCore
import FirebaseMessaging
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var firebaseReady = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // A missing plist must not crash the app: keep the build/run working
    // until the Firebase config is added to the Runner target.
    firebaseReady = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil
    if firebaseReady {
      FirebaseApp.configure()
    } else {
      print("push: GoogleService-Info.plist missing - FCM/APNs disabled")
    }
    UNUserNotificationCenter.current().delegate = self
    if firebaseReady {
      application.registerForRemoteNotifications()
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    guard firebaseReady else { return }
    Messaging.messaging().apnsToken = deviceToken
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    print("push: APNs registration failed: \(error.localizedDescription)")
  }
}
