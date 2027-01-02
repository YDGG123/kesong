import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var playerCore: KesongPlayerCore?
  private var prefs: KesongPrefs?
  private var account: KesongAccount?
  private var cache: KesongCache?
  private var share: KesongShare?
  private var pluginRuntime: KesongPluginRuntime?
  private var pluginHost: KesongPluginHost?
  private var secrets: KesongSecrets?
  private var webSession: KesongPluginWebSession?
  private var audioEffects: KesongAudioEffects?
  private var localMusic: KesongLocalMusic?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    playerCore = KesongPlayerCore(messenger: messenger)
    prefs = KesongPrefs(messenger: messenger)
    account = KesongAccount(messenger: messenger)
    cache = KesongCache(messenger: messenger)
    share = KesongShare(messenger: messenger)
    pluginRuntime = KesongPluginRuntime(messenger: messenger)
    pluginHost = KesongPluginHost(messenger: messenger)
    secrets = KesongSecrets(messenger: messenger)
    webSession = KesongPluginWebSession(messenger: messenger)
    KesongAudioEffects.shared.attach(messenger: messenger)
    audioEffects = KesongAudioEffects.shared
    localMusic = KesongLocalMusic(messenger: messenger)
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    webSession?.dispose()
    audioEffects?.dispose()
    super.applicationWillTerminate(application)
  }
}