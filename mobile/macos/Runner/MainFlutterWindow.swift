import Cocoa
import Vision
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    installTranslation(flutterViewController.engine.binaryMessenger)
    installOffice(flutterViewController.engine.binaryMessenger)

    let channel = FlutterMethodChannel(name: "assistant/receipt", binaryMessenger: flutterViewController.engine.binaryMessenger)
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
    super.awakeFromNib()
  }
}
