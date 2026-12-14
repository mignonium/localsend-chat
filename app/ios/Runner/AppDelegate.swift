import UIKit
import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    let channel = FlutterMethodChannel(
        name: "ios-delegate-channel",
        binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
        switch call.method {
        case "isReduceMotionEnabled":
          result(UIAccessibility.isReduceMotionEnabled)
        case "copyImageToClipboard":
          guard let args = call.arguments as? [String: Any],
                let path = args["path"] as? String,
                let image = UIImage(contentsOfFile: path) else {
            result(false)
            return
          }
          UIPasteboard.general.image = image
          result(true)
        case "saveImageToPhotos":
          guard let args = call.arguments as? [String: Any],
                let path = args["path"] as? String,
                let image = UIImage(contentsOfFile: path) else {
            result(false)
            return
          }
          UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
          result(true)
        default:
          result(FlutterMethodNotImplemented)
        }
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
