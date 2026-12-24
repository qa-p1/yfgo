import AppIntents
import Foundation

// What one can say to the phone or put on the action button: "Take me home with yfgo". Each opens the app at its page, the
// same way as a `yfgo://` link does.

@available(iOS 16.0, *)
struct TakeMeHome: AppIntent {
  static var title: LocalizedStringResource = "Take me home"
  static var openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult { go("home") }
}

@available(iOS 16.0, *)
struct TakeMeToWork: AppIntent {
  static var title: LocalizedStringResource = "Take me to work"
  static var openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult { go("work") }
}

@available(iOS 16.0, *)
struct WhereDidIPark: AppIntent {
  static var title: LocalizedStringResource = "Where did I park?"
  static var openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult { go("parked") }
}

@available(iOS 16.0, *)
struct LeavesNearMe: AppIntent {
  static var title: LocalizedStringResource = "Leaves near me"
  static var openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult { go("departures") }
}

@available(iOS 16.0, *)
struct RecordAWay: AppIntent {
  static var title: LocalizedStringResource = "Record a way"
  static var openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult { go("record") }
}

@available(iOS 16.0, *)
@MainActor
private func go(_ page: String) -> some IntentResult {
  if let url = URL(string: "yfgo://\(page)") { Opened.shared.open(url) }
  return .result()
}

@available(iOS 16.0, *)
struct Shortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: TakeMeHome(),
      phrases: ["Take me home with \(.applicationName)", "Drive home with \(.applicationName)"],
      shortTitle: "Take me home", systemImageName: "house")
    AppShortcut(
      intent: TakeMeToWork(),
      phrases: ["Take me to work with \(.applicationName)"],
      shortTitle: "Take me to work", systemImageName: "briefcase")
    AppShortcut(
      intent: WhereDidIPark(),
      phrases: ["Where did I park with \(.applicationName)", "Find my car with \(.applicationName)"],
      shortTitle: "Where did I park?", systemImageName: "parkingsign.circle")
    AppShortcut(
      intent: LeavesNearMe(),
      phrases: ["What leaves near me with \(.applicationName)"],
      shortTitle: "Leaves near me", systemImageName: "tram")
    AppShortcut(
      intent: RecordAWay(),
      phrases: ["Record a way with \(.applicationName)"],
      shortTitle: "Record a way", systemImageName: "record.circle")
  }
}
