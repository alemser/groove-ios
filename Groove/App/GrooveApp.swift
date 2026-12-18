import SwiftUI
import UserNotifications

@main
struct GrooveApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings = AppSettings()
    @State private var attention = AttentionCenter()
    @State private var nowPlaying = NowPlayingModel()
    @State private var messages = MessageCenter()
    @State private var updates = UpdateCenter()
    @State private var naming = BoardNaming()

    /// The unit tests run inside the app, on its settings: its screens would poll the board
    /// a test stands in for, and their requests would be recorded as the test's. A UI test
    /// drives the app from outside, and sees the screens.
    private static let isHostingUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if !Self.isHostingUnitTests {
                RootView()
                    .environment(settings)
                    .environment(attention)
                    .environment(appDelegate.navigation)
                    .environment(nowPlaying)
                    .environment(messages)
                    .environment(updates)
                    .environment(naming)
                    .tint(Brand.accent)
                    .preferredColorScheme(.dark)
            }
        }
    }
}

/// Owns `NavigationState` so a notification tap can route it: the delegate is
/// set at launch, before a tap that cold-starts the app is delivered.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let navigation = NavigationState()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        if let destination = NotificationDestination(userInfo: response.notification.request.content.userInfo) {
            navigation.open(destination)
        }
    }
}
