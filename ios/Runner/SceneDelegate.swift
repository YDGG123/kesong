import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    Self.handle(urlContexts: connectionOptions.urlContexts)
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    if Self.handle(urlContexts: URLContexts) { return }
    super.scene(scene, openURLContexts: URLContexts)
  }

  /// 处理文件管理器「用可颂打开」/ 分享来的 `.mplugin`/`.zip`；返回是否已消费。
  @discardableResult
  private static func handle(urlContexts: Set<UIOpenURLContext>) -> Bool {
    let urls = urlContexts.map { $0.url }
    let files = urls.filter { url in
      guard url.isFileURL else { return false }
      let ext = url.pathExtension.lowercased()
      return ext == "mplugin" || ext == "zip"
    }
    guard !files.isEmpty else { return false }
    KesongPluginHost.receive(urls: files)
    return files.count == urls.count
  }
}
