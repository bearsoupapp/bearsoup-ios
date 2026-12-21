import Bearsoup
import SwiftUI
import UserNotifications

// Project and address come from the scheme's environment, to test against the
// local help center without changing the code: BEARSOUP_PROJECT and
// BEARSOUP_HOST.
@main
struct ExampleApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        let environment = ProcessInfo.processInfo.environment
        Bearsoup.configure(
            project: environment["BEARSOUP_PROJECT"] ?? "acme",
            host: environment["BEARSOUP_HOST"].flatMap(URL.init(string:))
        )
        if let token = environment["BEARSOUP_TOKEN"] {
            Bearsoup.identify(token: token)
        } else {
            Bearsoup.identify(user: BearsoupUser(id: "example-1", email: "ana@example.com", name: "Ana"))
        }
    }

    var body: some Scene {
        WindowGroup { HomeView() }
    }
}

/// The same code as the README, so it really compiles.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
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

struct HomeView: View {
    @State private var unread = Bearsoup.unreadCount

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button {
                        Bearsoup.present(screen: "Início")
                    } label: {
                        HStack {
                            Label("Falar com o suporte", systemImage: "bubble.left.and.bubble.right")
                            Spacer()
                            if unread > 0 {
                                Text("\(unread)")
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.red))
                            }
                        }
                    }
                    Button("Perguntar sobre exportação") {
                        Bearsoup.present(message: "Como exporto meus relatórios?", screen: "Relatórios")
                    }
                }
                Section {
                    Button("Ativar notificações") {
                        Task {
                            let center = UNUserNotificationCenter.current()
                            if (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true {
                                UIApplication.shared.registerForRemoteNotifications()
                            }
                        }
                    }
                    Button("Sair", role: .destructive) { Bearsoup.logout() }
                }
            }
            .navigationTitle("Exemplo")
        }
        .onAppear {
            // BEARSOUP_OPEN=1 opens the conversation on its own: for tests and
            // screenshots.
            guard ProcessInfo.processInfo.environment["BEARSOUP_OPEN"] == "1" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                Bearsoup.present(message: "Como exporto meus relatórios?", screen: "Relatórios")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Bearsoup.unreadCountDidChangeNotification)) { _ in
            unread = Bearsoup.unreadCount
        }
    }
}
