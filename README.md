# Bearsoup for iOS

The Bearsoup chat inside your iOS app: the same conversation, AI and team as
the widget on your website. Look and settings come from the dashboard, so they
reach the app without a new release.

Requires iOS 15 or later and a plan with the mobile SDK.

## Install

In Xcode, **File › Add Package Dependencies**, and add this repository's URL.
Or in `Package.swift`:

```swift
.package(url: "https://github.com/bearsoupapp/bearsoup-ios", from: "0.1.0")
```

To let people attach photos they take on the spot, add
`NSCameraUsageDescription` to your app's `Info.plist`.

## Use

```swift
import Bearsoup

// Once, at launch:
Bearsoup.configure(project: "acme")

// After sign-in. The token is a JWT your server signs (see below):
Bearsoup.identify(token: identityToken)

// From your "Help" button, in UIKit or SwiftUI:
Bearsoup.present()

// On sign-out, so the next person doesn't see these conversations:
Bearsoup.logout()
```

### Open at the right place

```swift
// A help center article:
Bearsoup.present(article: "export-reports")

// A new conversation with text ready to send, about an article:
Bearsoup.present(message: "How do I export my reports?", about: "export-reports")

// Tell your team and the AI where the person is (by default, the screen's title):
Bearsoup.present(screen: "Billing")
```

### Who is chatting

`identify(token:)` proves who the person is: they see their conversations on
any device, and your team sees them as verified. Sign the token on your
server, never in the app, with the key in **Settings › Chat widget › Recognize
signed-in customers**. It is the same token as the website widget's.

Without a server, `identify(user:)` tells your team who is chatting, but
anyone can make those values up, so the person shows as unverified:

```swift
Bearsoup.identify(user: BearsoupUser(id: "42", email: "ana@acme.com", name: "Ana"))
```

### Unread replies

```swift
let count = Bearsoup.unreadCount

NotificationCenter.default.addObserver(
    forName: Bearsoup.unreadCountDidChangeNotification, object: nil, queue: .main
) { _ in
    helpButton.badge = Bearsoup.unreadCount
}
```

### Push notifications

When the AI or your team replies, the person gets a notification, even with
the app closed. Tapping it opens that conversation.

1. In Apple Developer, create a key with **Apple Push Notifications service
   (APNs)** and download the `.p8` file.
2. In the Bearsoup dashboard, open **Settings › Channels › iOS app** and enter
   the key, its Key ID, your Team ID and the app's Bundle ID.
3. In Xcode, add the **Push Notifications** capability to the app target.
4. Hand the device token and the notifications to the SDK:

```swift
import Bearsoup
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Bearsoup.configure(project: "acme")
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Bearsoup.setDeviceToken(deviceToken)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        if Bearsoup.isBearsoupNotification(notification.request.content.userInfo) {
            return await Bearsoup.presentationOptions()
        }
        return [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        Bearsoup.handleNotification(response.notification.request.content.userInfo)
    }
}
```

Ask for permission when it makes sense in your app, then register:

```swift
let granted = try await UNUserNotificationCenter.current()
    .requestAuthorization(options: [.alert, .sound, .badge])
if granted { UIApplication.shared.registerForRemoteNotifications() }
```

In SwiftUI, attach the delegate with
`@UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate`.

The device is linked to the person once they have a conversation, and moves
with `identify`; `logout()` unlinks it. Builds installed from Xcode get pushes
through the APNs sandbox, and App Store, TestFlight and Ad Hoc builds through
production: the SDK reads which one from the provisioning profile. The
simulator can't receive remote notifications, so test on a device.

### Custom domain

If your help center has its own domain, pass it as `host`:

```swift
Bearsoup.configure(project: "acme", host: URL(string: "https://help.acme.com"))
```

## Troubleshooting

The SDK writes to the Xcode console with the `[Bearsoup]` prefix, for example
when the plan doesn't include the mobile SDK or an identity token is rejected.

If pushes don't arrive, the iOS app card in the dashboard shows the last error
Apple returned, such as a revoked key or a Bundle ID that doesn't match.

## Development

```sh
# Unit tests:
xcodebuild test -scheme Bearsoup -destination 'platform=iOS Simulator,name=iPhone 17 Pro'

# Example app and its UI test, against a help center whose plan includes the
# mobile SDK (xcodegen generates the Xcode project):
cd Example && xcodegen
TEST_RUNNER_BEARSOUP_HOST=https://acme.bearsoup.app \
TEST_RUNNER_BEARSOUP_PROJECT=acme \
xcodebuild test -project BearsoupExample.xcodeproj -scheme BearsoupExample \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

## License

MIT. See [LICENSE](LICENSE).
