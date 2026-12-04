import SwiftUI
import UserNotifications
import BeanieKitCore

/// Posts `ActivityNotice`s as Mac notifications (M7 phase 1). Nothing is posted for a kind the owner has not
/// switched on, and nothing at all in a build without a bundle id (tests, `swift run`).
@MainActor enum BKNotices {
    static var available: Bool { Bundle.main.bundleIdentifier != nil }

    static func post(_ notices: [ActivityNotice], enabled: Set<NotificationKind> = NotificationKind.enabled()) {
        guard available else { return }
        for notice in notices where enabled.contains(notice.kind) {
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
        }
    }

    /// Asks macOS for permission; called only when the owner switches a kind on.
    static func requestPermission() async -> Bool {
        guard available else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func denied() async -> Bool {
        guard available else { return false }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}

/// Without a delegate macOS drops a notification while the app is frontmost. This one shows it as a banner anyway.
final class BKNoticeDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = BKNoticeDelegate()
    /// What to show for a notification that arrives while BeanieKit is in front.
    static let foregroundOptions: UNNotificationPresentationOptions = [.banner, .list, .sound]
    /// Installs the delegate; a no-op in a build without a bundle id (tests, `swift run`).
    @MainActor static func install() {
        guard BKNotices.available else { return }
        UNUserNotificationCenter.current().delegate = shared
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        Self.foregroundOptions
    }
}

/// Settings › Notifications: one switch per kind, all off by default.
struct BKNotificationSettings: View {
    @AppStorage(NotificationKind.runFinished.defaultsKey) private var runFinished = false
    @AppStorage(NotificationKind.approvalWaiting.defaultsKey) private var approvalWaiting = false
    @AppStorage(NotificationKind.cleanupFinished.defaultsKey) private var cleanupFinished = false
    @AppStorage(NotificationKind.checkFinished.defaultsKey) private var checkFinished = false
    @State private var denied = false
    @Environment(\.bkHosted) private var hosted
    private var captionFont: Font { hosted ? BKType.small : WorkshopType.caption }
    private var captionColor: Color { hosted ? BKColor.ink2 : .secondary }

    private func binding(_ kind: NotificationKind) -> Binding<Bool> {
        let value: Binding<Bool>
        switch kind {
        case .runFinished: value = $runFinished
        case .approvalWaiting: value = $approvalWaiting
        case .cleanupFinished: value = $cleanupFinished
        case .checkFinished: value = $checkFinished
        }
        return Binding(get: { value.wrappedValue }, set: { on in
            value.wrappedValue = on
            if on { Task { _ = await BKNotices.requestPermission(); denied = await BKNotices.denied() } }
        })
    }

    var body: some View {
        Form {
            Text("BeanieKit can tell you when something finishes or needs you. Notices say only what happened, never a prompt, title or file name.")
                .font(captionFont).foregroundStyle(captionColor).fixedSize(horizontal: false, vertical: true)
            ForEach(NotificationKind.allCases, id: \.self) { kind in
                Toggle(kind.settingsLabel, isOn: binding(kind)).accessibilityIdentifier("bk.settings.notify." + kind.rawValue)
                Text(kind.settingsHelp).font(captionFont).foregroundStyle(captionColor)
            }
            if denied {
                Text("Notifications are off for BeanieKit in System Settings › Notifications.")
                    .font(captionFont).foregroundStyle(hosted ? BKColor.state(.needsYou) : .orange)
            }
        }
        .padding(24).frame(width: 640).frame(minHeight: 300, alignment: .top)
        .task { denied = await BKNotices.denied() }
    }
}
