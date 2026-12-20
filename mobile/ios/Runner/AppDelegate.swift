import Flutter
import UIKit
import Vision
import UserNotifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.lumosuite.aiAssistant.mailSync", earliestBeginInSeconds: 1800)
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.lumosuite.aiAssistant.sourceSync", earliestBeginInSeconds: 3600)
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.lumosuite.aiAssistant.ledgerSync", earliestBeginInSeconds: 1800)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    installTranslation(engineBridge.applicationRegistrar.messenger())
    installOffice(engineBridge.applicationRegistrar.messenger())
    let notifications = FlutterMethodChannel(
      name: "assistant/notifications", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    notifications.setMethodCallHandler { call, result in
      guard call.method == "openSettings" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let destination: String
      if #available(iOS 16.0, *) {
        destination = UIApplication.openNotificationSettingsURLString
      } else {
        destination = UIApplication.openSettingsURLString
      }
      guard let url = URL(string: destination) else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
    }
    let channel = FlutterMethodChannel(name: "assistant/receipt", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      let travel = call.method == "travel" ? call.arguments as? [String: Any] : nil
      let bytes = (travel?["bytes"] ?? call.arguments) as? FlutterStandardTypedData
      let lab = call.method == "lab"
      guard (call.method == "read" || travel != nil || lab), let bytes else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        if let language = travel?["language"] as? String {
          let locales = ["zh":"zh-Hans","en":"en-US","ja":"ja-JP","ko":"ko-KR","de":"de-DE","fr":"fr-FR","es":"es-ES","it":"it-IT"]
          request.recognitionLanguages = [locales[language] ?? "en-US"]
        } else {
          request.recognitionLanguages = ["zh-Hans", "en-US"]
        }
        do {
          try VNImageRequestHandler(data: bytes.data, options: [:]).perform([request])
          if lab {
            let cells = (request.results ?? []).compactMap { item -> [Any]? in
              guard let text = item.topCandidates(1).first?.string else { return nil }
              let box = item.boundingBox
              return [text, Double(box.minX), Double(1 - box.midY), Double(box.height)]
            }
            DispatchQueue.main.async { result(cells) }
            return
          }
          let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
          DispatchQueue.main.async { result(lines.joined(separator: "\n")) }
        } catch {
          DispatchQueue.main.async { result(FlutterError(code: "ocr", message: "无法识别图片", details: nil)) }
        }
      }
    }
  }
}
