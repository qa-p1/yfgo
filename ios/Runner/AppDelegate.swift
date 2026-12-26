import Flutter
import UIKit
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // New maps at night: see lib/world/night.dart.
    WorkmanagerPlugin.registerBGProcessingTask(withIdentifier: "io.github.qap1.yfgo.maps")
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    DispatchQueue.global(qos: .utility).async { Backup.leaveOut() }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let own = engineBridge.pluginRegistry.registrar(forPlugin: "yfgo") {
      Opened.shared.attach(own.messenger())
      SystemCalls.shared.attach(own.messenger())
      #if YFGO_CARPLAY
        CarLink.shared.attach(own.messenger())
      #endif
    }
  }
}
