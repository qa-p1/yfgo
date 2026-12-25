// The screen of the car on an iPhone. Apple gives the right for it only on request, so it is not in the usual build. With the
// right: add `com.apple.developer.carplay-maps` to the entitlements, `YFGO_CARPLAY` to SWIFT_ACTIVE_COMPILATION_CONDITIONS, set
// UIApplicationSupportsMultipleScenes in Info.plist, and build with `--dart-define=YFGO_CARPLAY=true`. Guidance stays in
// `lib/guide/car_link.dart`, and here is only what is shown.
#if YFGO_CARPLAY
  import CarPlay
  import Flutter
  import UIKit
  import maplibre_native

  /// Talks with Dart.
  final class CarLink {
    static let shared = CarLink()
    private var channel: FlutterMethodChannel?
    private var words: [String: String] = [
      "where": "Where to?", "search": "Search", "end": "End", "quiet": "Quiet", "speak": "Speak", "nothing": "Nothing found",
      "there": "You are there", "phone": "Open yfgo on the phone once.",
    ]
    private(set) var view: [String: Any] = [:]
    private(set) var folder = ""
    private(set) var ready = false
    var heard: (() -> Void)?
    var connected = false {
      didSet { if ready { channel?.invokeMethod("connected", arguments: connected) } }
    }

    func attach(_ messenger: FlutterBinaryMessenger) {
      let c = FlutterMethodChannel(name: "yfgo/car", binaryMessenger: messenger)
      c.setMethodCallHandler { [weak self] call, result in
        guard let self else { return result(nil) }
        switch call.method {
        case "ready":
          let said = call.arguments as? [String: Any] ?? [:]
          self.words.merge(said["words"] as? [String: String] ?? [:]) { $1 }
          self.folder = said["folder"] as? String ?? ""
          self.ready = true
          result(self.connected)
          self.heard?()
        case "view":
          self.view = call.arguments as? [String: Any] ?? [:]
          result(nil)
          self.heard?()
        default: result(FlutterMethodNotImplemented)
        }
      }
      channel = c
    }

    func word(_ k: String) -> String { words[k] ?? k }

    func ask(_ method: String, _ with: Any? = nil, then: @escaping (Any?) -> Void = { _ in }) {
      guard ready, let channel else { return then(word("phone")) }
      channel.invokeMethod(method, arguments: with) { a in then(a is FlutterError ? nil : a) }
    }
  }

  final class CarPlayScene: UIResponder, CPTemplateApplicationSceneDelegate, CPMapTemplateDelegate, CPSearchTemplateDelegate {
    private var link: CPInterfaceController?
    private var window: CPWindow?
    private var engine: FlutterEngine?
    private var map: FlutterMethodChannel?
    private var drawn = false
    private var far: Any?
    private let screen = CPMapTemplate()
    private var session: CPNavigationSession?
    private var trip: CPTrip?
    private var turn: CPManeuver?
    private var turnKey = ""
    private var version = -1
    private var quiet: Bool?
    private var waiting: DispatchWorkItem?

    func templateApplicationScene(
      _ scene: CPTemplateApplicationScene, didConnect controller: CPInterfaceController, to window: CPWindow
    ) {
      link = controller
      self.window = window
      screen.mapDelegate = self
      screen.automaticallyHidesNavigationBar = false
      controller.setRootTemplate(screen, animated: false, completion: nil)
      CarLink.shared.heard = { [weak self] in self?.tell() }
      CarLink.shared.connected = true
      buttons()
      tell()
    }

    func templateApplicationScene(
      _ scene: CPTemplateApplicationScene, didDisconnect controller: CPInterfaceController, from window: CPWindow
    ) {
      CarLink.shared.heard = nil
      CarLink.shared.connected = false
      session?.finishTrip()
      session = nil
      engine?.viewController = nil
      engine?.destroyContext()
      engine = nil
      map = nil
      drawn = false
      self.window = nil
      link = nil
    }

    // The map: `carMap` of `lib/guide/car_map.dart`, in an engine of its own.

    private func open() {
      guard engine == nil, let window, CarLink.shared.ready else { return }
      let e = FlutterEngine(name: "car-map", project: nil, allowHeadlessExecution: true)
      e.run(
        withEntrypoint: "carMap", libraryURI: "package:yfgo/guide/car_map.dart", initialRoute: nil,
        entrypointArgs: [CarLink.shared.folder])
      if let r = e.registrar(forPlugin: "MaplibreNativePlugin") { MaplibreNativePlugin.register(with: r) }
      let c = FlutterMethodChannel(name: "yfgo/car-map", binaryMessenger: e.binaryMessenger)
      c.setMethodCallHandler { [weak self] call, result in
        guard let self, call.method == "ready" else { return result(FlutterMethodNotImplemented) }
        result(nil)
        self.drawn = true
        self.sendFree()
        var v = CarLink.shared.view
        if let far = self.far { v["far"] = far }
        if v["at"] != nil { c.invokeMethod("view", arguments: v) }
      }
      map = c
      engine = e
      let page = FlutterViewController(engine: e, nibName: nil, bundle: nil)
      page.additionalSafeAreaInsets = .zero
      window.rootViewController = page
    }

    private func sendFree() {
      guard drawn, let window, window.bounds.width > 0, window.bounds.height > 0 else { return }
      let i = window.safeAreaInsets
      let s = window.bounds.size
      map?.invokeMethod(
        "free",
        arguments: [
          Double(i.left / s.width), Double(i.top / s.height), Double(i.right / s.width), Double(i.bottom / s.height),
        ])
    }

    func mapTemplate(_ mapTemplate: CPMapTemplate, panWith direction: CPMapTemplate.PanDirection) {}

    // What the car shows.

    private func tell() {
      open()
      let v = CarLink.shared.view
      if let f = v["far"] { far = f }
      if drawn, v["at"] != nil {
        sendFree()
        map?.invokeMethod("view", arguments: v)
      }
      let on = v["on"] as? Bool ?? false
      if quiet != v["quiet"] as? Bool || (session != nil) != on { quiet = v["quiet"] as? Bool; buttons(on) }
      guard on, let left = v["left"] as? [String: Any], let next = v["next"] as? [String: Any] else {
        session?.finishTrip()
        session = nil
        turnKey = ""
        return
      }
      let n = (v["version"] as? NSNumber)?.intValue ?? 0
      if session == nil || trip == nil || version != n {
        version = n
        begin(v)
      }
      let seconds = (v["seconds"] as? NSNumber)?.doubleValue ?? 0
      if let trip {
        screen.updateEstimates(
          CPTravelEstimates(distanceRemaining: length(left), timeRemaining: seconds), for: trip)
      }
      let words = next["words"] as? String ?? ""
      let key = "\(words) \(next["act"] ?? "")"
      if key != turnKey {
        turnKey = key
        var all = [maneuver(next)]
        if let then = v["then"] as? [String: Any] { all.append(maneuver(then)) }
        turn = all.first
        session?.upcomingManeuvers = all
      }
      if let turn {
        let metres = (next["metres"] as? NSNumber)?.doubleValue ?? 0
        let all = max((left["metres"] as? NSNumber)?.doubleValue ?? 1, 1)
        session?.updateEstimates(
          CPTravelEstimates(distanceRemaining: length(next), timeRemaining: seconds * min(metres / all, 1)), for: turn)
      }
    }

    private func begin(_ v: [String: Any]) {
      session?.cancelTrip()
      let spot = { (k: String) -> MKMapItem in
        let p = (v[k] as? [NSNumber])?.map { $0.doubleValue } ?? [0, 0]
        return MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: p[1], longitude: p[0])))
      }
      let to = spot("end")
      to.name = v["to"] as? String
      let choice = CPRouteChoice(summaryVariants: [v["to"] as? String ?? ""], additionalInformationVariants: [], selectionSummaryVariants: [])
      let t = CPTrip(origin: spot("at"), destination: to, routeChoices: [choice])
      trip = t
      turnKey = ""
      session = screen.startNavigationSession(for: t)
    }

    private func length(_ v: [String: Any]) -> Measurement<UnitLength> {
      let unit: UnitLength
      switch v["unit"] as? String {
      case "km": unit = .kilometers
      case "mi": unit = .miles
      case "ft": unit = .feet
      case "yd": unit = .yards
      default: unit = .meters
      }
      return Measurement(value: (v["n"] as? NSNumber)?.doubleValue ?? 0, unit: unit)
    }

    private func maneuver(_ v: [String: Any]) -> CPManeuver {
      let m = CPManeuver()
      m.instructionVariants = [v["words"] as? String ?? "", v["street"] as? String ?? ""].filter { !$0.isEmpty }
      m.symbolImage = UIImage(systemName: sign(v["act"] as? String ?? ""))
      return m
    }

    private func sign(_ act: String) -> String {
      switch act {
      case "slightLeft", "keepLeft", "exitLeft": return "arrow.up.left"
      case "left": return "arrow.turn.up.left"
      case "sharpLeft": return "arrow.down.left"
      case "slightRight", "keepRight", "exitRight": return "arrow.up.right"
      case "right": return "arrow.turn.up.right"
      case "sharpRight": return "arrow.down.right"
      case "uTurn": return "arrow.uturn.left"
      case "merge": return "arrow.triangle.merge"
      case "roundabout": return "arrow.triangle.2.circlepath"
      case "ferry": return "ferry"
      case "stop": return "mappin"
      case "arrive": return "flag.checkered"
      default: return "arrow.up"
      }
    }

    private func buttons(_ on: Bool = false) {
      let w = CarLink.shared
      let whereTo = CPBarButton(title: w.word("where")) { [weak self] _ in self?.places() }
      screen.leadingNavigationBarButtons = [whereTo]
      let isQuiet = quiet ?? false
      screen.trailingNavigationBarButtons =
        on
        ? [
          CPBarButton(title: w.word("end")) { _ in w.ask("end") },
          CPBarButton(title: w.word(isQuiet ? "speak" : "quiet")) { _ in w.ask("quiet", !isQuiet) },
        ] : []
      let closer = CPMapButton { [weak self] _ in self?.map?.invokeMethod("closer", arguments: 1.0) }
      closer.image = UIImage(systemName: "plus.magnifyingglass")
      let further = CPMapButton { [weak self] _ in self?.map?.invokeMethod("closer", arguments: -1.0) }
      further.image = UIImage(systemName: "minus.magnifyingglass")
      screen.mapButtons = [closer, further]
    }

    // Where to.

    private func rows(_ a: Any?) -> [CPListItem] {
      (a as? [[String: Any]] ?? []).prefix(6).enumerated().map { i, x in
        let r = CPListItem(text: x["title"] as? String ?? "", detailText: x["text"] as? String)
        r.handler = { [weak self] _, done in
          self?.go(i)
          done()
        }
        return r
      }
    }

    private func go(_ i: Int) {
      CarLink.shared.ask("go", i) { [weak self] why in
        guard let self else { return }
        self.link?.popToRootTemplate(animated: true, completion: nil)
        if let why = why as? String { self.say(why) }
      }
    }

    private func say(_ what: String) {
      let ok = CPAlertAction(title: "OK", style: .default) { [weak self] _ in self?.link?.dismissTemplate(animated: true, completion: nil) }
      link?.presentTemplate(CPAlertTemplate(titleVariants: [what], actions: [ok]), animated: true, completion: nil)
    }

    private func places() {
      CarLink.shared.ask("places") { [weak self] a in
        guard let self else { return }
        if let why = a as? String { return self.say(why) }
        let list = CPListTemplate(title: CarLink.shared.word("where"), sections: [CPListSection(items: self.rows(a))])
        list.emptyViewTitleVariants = [CarLink.shared.word("nothing")]
        list.trailingNavigationBarButtons = [
          CPBarButton(title: CarLink.shared.word("search")) { [weak self] _ in
            let s = CPSearchTemplate()
            s.delegate = self
            self?.link?.pushTemplate(s, animated: true, completion: nil)
          }
        ]
        self.link?.pushTemplate(list, animated: true, completion: nil)
      }
    }

    func searchTemplate(
      _ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String, completionHandler: @escaping ([CPListItem]) -> Void
    ) {
      waiting?.cancel()
      guard !searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return completionHandler([]) }
      let w = DispatchWorkItem { [weak self] in
        CarLink.shared.ask("search", searchText) { a in completionHandler(self?.rows(a) ?? []) }
      }
      waiting = w
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    func searchTemplate(
      _ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem, completionHandler: @escaping () -> Void
    ) {
      item.handler?(item, completionHandler) ?? completionHandler()
    }
  }
#endif
