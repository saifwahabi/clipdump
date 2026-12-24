import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

final class LifeNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LifeNotificationDelegate()
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if #available(macOS 11.0, *) {
            completionHandler([.banner, .sound, .list])
        } else {
            completionHandler([.alert, .sound])
        }
    }
}


extension NativeLifeBridge {
    static func postLifeNotification(title: String, body: String) {
        let sendBlock = {
            let safeBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if Bundle.main.bundlePath.hasSuffix(".app") {
                let center = UNUserNotificationCenter.current()
                center.delegate = LifeNotificationDelegate.shared
                center.getNotificationSettings { settings in
                    if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
                        let content = UNMutableNotificationContent()
                        content.title = title
                        content.body = safeBody
                        let req = UNNotificationRequest(
                            identifier: "clipdump.action.\(UUID().uuidString)",
                            content: content,
                            trigger: nil
                        )
                        center.add(req, withCompletionHandler: nil)
                    } else if settings.authorizationStatus == .notDetermined {
                        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                            if granted {
                                let content = UNMutableNotificationContent()
                                content.title = title
                                content.body = safeBody
                                let req = UNNotificationRequest(
                                    identifier: "clipdump.action.\(UUID().uuidString)",
                                    content: content,
                                    trigger: nil
                                )
                                center.add(req, withCompletionHandler: nil)
                            }
                        }
                    } else {
                        DispatchQueue.global(qos: .utility).async {
                            let script = "display notification \"\(escapeAppleScriptString(safeBody))\" with title \"\(escapeAppleScriptString(title))\""
                            _ = NativeLifeBridge.runAppleScript(script)
                        }
                    }
                }
            } else {
                DispatchQueue.global(qos: .utility).async {
                    let script = "display notification \"\(escapeAppleScriptString(safeBody))\" with title \"\(escapeAppleScriptString(title))\""
                    _ = NativeLifeBridge.runAppleScript(script)
                }
            }
        }
        if Thread.isMainThread { sendBlock() } else { DispatchQueue.main.async { sendBlock() } }
    }

}
