import AudioToolbox
import Flutter
import Foundation
import UIKit

/// Files and links that other apps give to yfgo. They wait here until the app is ready to hear them.
final class Opened {
  static let shared = Opened()
  private var channel: FlutterMethodChannel?
  private var waiting: [[String: String]] = []
  private var heard = false

  func attach(_ messenger: FlutterBinaryMessenger) {
    let c = FlutterMethodChannel(name: "yfgo/open", binaryMessenger: messenger)
    c.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "waiting" else { return result(FlutterMethodNotImplemented) }
      self.heard = true
      result(self.waiting)
      self.waiting = []
    }
    channel = c
  }

  func open(_ url: URL) {
    guard url.isFileURL else { return tell(["text": url.absoluteString]) }
    // Another app lends the file only for a moment, so it is copied before it is read.
    let lent = url.startAccessingSecurityScopedResource()
    defer { if lent { url.stopAccessingSecurityScopedResource() } }
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent("opened", isDirectory: true)
    try? files.removeItem(at: folder)
    do {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      let to = folder.appendingPathComponent("file")
      try files.copyItem(at: url, to: to)
      tell(["path": to.path, "name": url.lastPathComponent])
    } catch {
      NSLog("yfgo open: the file could not be read")
    }
  }

  private func tell(_ what: [String: String]) {
    if heard, let channel { channel.invokeMethod("open", arguments: what) } else { waiting.append(what) }
  }
}

/// Maps, voices and pieces of the map can be loaded again. Without this, gigabytes of them would go into the person's iCloud. What is
/// their own, such as saved places, stays in the backup of the device.
enum Backup {
  static let without = ["regions", "near", "world", "kept", "small", "models"]

  static func leaveOut() {
    let files = FileManager.default
    guard let root = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
    for name in without {
      var folder = root.appendingPathComponent(name, isDirectory: true)
      do {
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
      } catch {
        NSLog("yfgo backup: a folder could not be left out")
      }
    }
  }
}

/// While a map is loading, the system lets yfgo go on for about half a minute after another app came to the front. Without asking it
/// ends within seconds, also for who only answers a message.
final class Breath {
  static let shared = Breath()
  private var task = UIBackgroundTaskIdentifier.invalid
  private var hears = false
  var loads = false {
    didSet {
      if !loads { end() }
      guard !hears else { return }
      hears = true
      let all = NotificationCenter.default
      all.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
        self?.begin()
      }
      all.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
        self?.end()
      }
    }
  }

  private func begin() {
    guard loads, task == .invalid else { return }
    task = UIApplication.shared.beginBackgroundTask(withName: "maps") { [weak self] in self?.end() }
  }

  private func end() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}

/// What Flutter has no word for: knocks that are felt in a pocket, also with the screen off.
final class SystemCalls {
  static let shared = SystemCalls()
  private var channel: FlutterMethodChannel?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let c = FlutterMethodChannel(name: "yfgo/system", binaryMessenger: messenger)
    c.setMethodCallHandler { call, result in
      if call.method == "loads" {
        Breath.shared.loads = call.arguments as? Bool ?? false
        return result(nil)
      }
      guard call.method == "knock" else { return result(FlutterMethodNotImplemented) }
      let times = call.arguments as? [Int] ?? []
      // The system knows one length only, so a long knock is two that touch.
      let starts = times.first ?? 0 > 400 ? [0.0, 0.45] : times.indices.map { Double($0) * 0.7 }
      for t in starts {
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
      }
      result(nil)
    }
    channel = c
  }
}
