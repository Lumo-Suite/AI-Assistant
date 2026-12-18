#if !targetEnvironment(simulator)
#error("Only for an isolated simulator")
#endif
import UIKit
import EventKit

@main
final class CalendarFixture: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    let store = EKEventStore()
    let receipt = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("receipt")
    do {
      guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
            let source = store.sources.first(where: { $0.sourceType == .local }) else {
        throw NSError(domain: "No local calendar access", code: 1)
      }
      var day = Calendar(identifier: .gregorian)
      day.timeZone = .current
      let date = day.date(from: DateComponents(year: 2027, month: 2, day: 18))!
      for title in ["QA One", "QA Two"] {
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = title
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        func add(_ name: String, _ start: Int, _ end: Int, all: Bool = false) throws {
          let event = EKEvent(eventStore: store)
          event.calendar = calendar
          event.title = name
          event.location = "QA Room"
          event.startDate = day.date(byAdding: .minute, value: start, to: date)
          event.endDate = day.date(byAdding: .minute, value: end, to: date)
          event.isAllDay = all
          try store.save(event, span: .thisEvent, commit: true)
        }
        if title == "QA One" {
          try add("Night", -30, 30)
          try add("Design", 540, 630)
          try add("Review", 600, 660)
          try add("Lunch", 720, 780)
          try add("Yesterday", -60, 0)
          try add("Tomorrow", 1440, 1500)
        } else {
          try add("Private", 0, 1440, all: true)
        }
      }
      try "ready".write(to: receipt, atomically: true, encoding: .utf8)
    } catch {
      try? String(describing: error).write(to: receipt, atomically: true, encoding: .utf8)
    }
    return true
  }
}
