import SwiftUI
import Translation
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

@available(iOS 18.0, macOS 15.0, *)
private struct TranslationPanel: View {
  let source: Locale.Language
  let target: Locale.Language
  let lines: [String]
  let preparing: Bool
  let finish: @MainActor (Any) -> Void

  var body: some View {
    VStack(spacing: 20) {
      ProgressView(preparing ? "正在准备离线语言包" : "正在翻译")
      Button("取消") {
        finish(FlutterError(code: "cancelled", message: "已取消翻译", details: nil))
      }
    }
    .frame(minWidth: 250, minHeight: 160)
    .translationTask(source: source, target: target) { session in
      do {
        if preparing {
          try await session.prepareTranslation()
          await finish(true)
          return
        }
        var translated = [String]()
        for line in lines {
          try Task.checkCancellation()
          translated.append(try await session.translate(line).targetText)
        }
        await finish(translated)
      } catch {
        await finish(FlutterError(code: "model", message: "翻译失败，请核对语种及系统语言包", details: nil))
      }
    }
  }
}

@MainActor
func installTranslation(_ messenger: FlutterBinaryMessenger) {
  let channel = FlutterMethodChannel(name: "assistant/translation", binaryMessenger: messenger)
  channel.setMethodCallHandler { call, result in
    guard ["translate", "availability", "prepare"].contains(call.method) else { result(FlutterMethodNotImplemented); return }
    guard #available(iOS 18.0, macOS 15.0, *) else {
      result(FlutterError(code: "version", message: "需要 iOS 18 或 macOS 15 及以上版本", details: nil))
      return
    }
    guard let args = call.arguments as? [String: Any],
          let from = args["source"] as? String, let to = args["target"] as? String,
          from != to else {
      result(FlutterError(code: "input", message: "请核对语种和原文", details: nil))
      return
    }
    let source = Locale.Language(identifier: from == "zh" ? "zh-Hans" : from)
    let target = Locale.Language(identifier: to == "zh" ? "zh-Hans" : to)
    if call.method == "availability" {
      Task { @MainActor in
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: result("installed")
        case .supported: result("download")
        case .unsupported: result("unsupported")
        @unknown default: result("unknown")
        }
      }
      return
    }
    let preparing = call.method == "prepare"
    let lines = args["lines"] as? [String] ?? []
    guard preparing || ((1...60).contains(lines.count) && lines.joined().utf16.count <= 4000) else {
      result(FlutterError(code: "input", message: "请核对原文", details: nil))
      return
    }
    #if os(iOS)
    let parent = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .flatMap { $0.windows }.first { $0.isKeyWindow }?.rootViewController
    #else
    let parent = NSApp.keyWindow?.contentViewController
    #endif
    guard let parent, parent.presentedViewControllersEmpty else {
      result(FlutterError(code: "busy", message: "请关闭其他对话框后重试", details: nil))
      return
    }
    var completed = false
    let panel = TranslationPanel(
      source: source, target: target, lines: lines, preparing: preparing
    ) { [weak parent] response in
      guard !completed else { return }
      completed = true
      #if os(iOS)
      parent?.dismiss(animated: true)
      #else
      parent?.dismiss(nil)
      #endif
      result(response)
    }
    #if os(iOS)
    let controller = UIHostingController(rootView: panel)
    controller.isModalInPresentation = true
    parent.present(controller, animated: true)
    #else
    parent.presentAsSheet(NSHostingController(rootView: panel))
    #endif
  }
}

#if os(iOS)
private extension UIViewController {
  var presentedViewControllersEmpty: Bool { presentedViewController == nil }
}
#else
private extension NSViewController {
  var presentedViewControllersEmpty: Bool { presentedViewControllers?.isEmpty ?? true }
}
#endif
