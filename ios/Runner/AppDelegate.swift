import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var playerCore: MoPlayerCore?
  private var prefs: MoPrefs?
  private var account: MoAccount?
  private var cache: MoCache?
  private var share: MoShare?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    playerCore = MoPlayerCore(messenger: messenger)
    prefs = MoPrefs(messenger: messenger)
    account = MoAccount(messenger: messenger)
    cache = MoCache(messenger: messenger)
    share = MoShare(messenger: messenger)
  }
}