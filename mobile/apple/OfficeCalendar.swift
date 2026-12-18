import EventKit
#if os(iOS)
import Flutter
import UIKit
#else
import FlutterMacOS
import AppKit
#endif

private func hasCalendarAccess() -> Bool {
  let state = EKEventStore.authorizationStatus(for: .event)
  if #available(iOS 17, macOS 14, *) { return state == .fullAccess }
  return state == .authorized
}

@MainActor
func installOffice(_ messenger: FlutterBinaryMessenger) {
  let channel = FlutterMethodChannel(name: "assistant/office", binaryMessenger: messenger)
  channel.setMethodCallHandler { call, result in
    if call.method == "googleCalendarScheme" {
      let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
      let schemes = types?.compactMap { $0["CFBundleURLSchemes"] as? [String] }.flatMap { $0 }
      result(schemes?.first { $0.hasPrefix("com.googleusercontent.apps.") })
      return
    }
    let args = call.arguments as? [String: Any]
    if call.method == "share" {
      guard let text = args?["text"] as? String, (1...50000).contains(text.utf16.count) else {
        result(FlutterError(code: "text", message: "分享内容无效", details: nil))
        return
      }
      #if os(iOS)
      guard let parent = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
        .filter({ $0.activationState == .foregroundActive })
        .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController,
        parent.presentedViewController == nil else {
        result(FlutterError(code: "share", message: "请关闭其他对话框", details: nil))
        return
      }
      let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
      sheet.popoverPresentationController?.sourceView = parent.view
      sheet.popoverPresentationController?.sourceRect = CGRect(x: parent.view.bounds.midX, y: parent.view.bounds.midY, width: 1, height: 1)
      parent.present(sheet, animated: true)
      #else
      guard let view = NSApp.keyWindow?.contentView else {
        result(FlutterError(code: "share", message: "分享窗口不可用", details: nil))
        return
      }
      NSSharingServicePicker(items: [text]).show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
      #endif
      result(nil)
      return
    }
    if call.method == "access" {
      guard call.arguments as? Bool == true, !hasCalendarAccess() else {
        result(hasCalendarAccess())
        return
      }
      let store = EKEventStore()
      let completion: (Bool, Error?) -> Void = { [store] granted, _ in
        DispatchQueue.main.async {
          withExtendedLifetime(store) { result(granted && hasCalendarAccess()) }
        }
      }
      if #available(iOS 17, macOS 14, *) {
        store.requestFullAccessToEvents(completion: completion)
      } else {
        store.requestAccess(to: .event, completion: completion)
      }
      return
    }
    guard hasCalendarAccess() else {
      result(FlutterError(code: "denied", message: "日历读取未授权", details: nil))
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let store = EKEventStore()
      let calendars = store.calendars(for: .event)
      if call.method == "sources" {
        let rows = calendars.map { ["id": $0.calendarIdentifier, "name": $0.title, "account": $0.source.title] }
        DispatchQueue.main.async { result(rows) }
        return
      }
      guard call.method == "events", let from = args?["from"] as? Int64,
            let to = args?["to"] as? Int64, to > from, to - from <= 90000000,
            let ids = args?["ids"] as? [String], (1...100).contains(ids.count) else {
        DispatchQueue.main.async { result(FlutterError(code: "selection", message: "请核对日期和日历", details: nil)) }
        return
      }
      let selected = calendars.filter { ids.contains($0.calendarIdentifier) }
      guard selected.count == ids.count else {
        DispatchQueue.main.async { result(FlutterError(code: "selection", message: "日历已变化，请刷新", details: nil)) }
        return
      }
      let predicate = store.predicateForEvents(withStart: Date(timeIntervalSince1970: Double(from)/1000),
        end: Date(timeIntervalSince1970: Double(to)/1000), calendars: selected)
      var rows = [[String: Any]]()
      for event in store.events(matching: predicate) where event.status != .canceled {
        if event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) == true { continue }
        guard let calendar = event.calendar, let start = event.startDate, let end = event.endDate, end > start else { continue }
        rows.append(["source": calendar.calendarIdentifier, "title": event.title ?? "",
          "start": Int64(start.timeIntervalSince1970 * 1000), "end": Int64(end.timeIntervalSince1970 * 1000),
          "busy": event.availability != .free, "all": event.isAllDay, "location": event.location ?? ""])
      }
      DispatchQueue.main.async { result(rows) }
    }
  }
}
