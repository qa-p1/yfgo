import FlutterMacOS
import Foundation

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
