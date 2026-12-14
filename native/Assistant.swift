import AppKit
import Speech
import EventKit
import AVFoundation
import ApplicationServices

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(message.utf8))
    exit(1)
}
let args = CommandLine.arguments
if args.count < 2 { fail("缺少操作") }

final class Dictation {
    let audio = AVAudioEngine()
    let request = SFSpeechAudioBufferRecognitionRequest()
    var recognition: SFSpeechRecognitionTask?
    var latest = ""
    var ended = false

    func listen() {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), recognizer.isAvailable else {
            fail("系统语音识别不可用")
        }
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { fail("没有可用麦克风") }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            self.request.append(buffer)
        }
        do { try audio.start() } catch { fail(error.localizedDescription) }
        recognition = recognizer.recognitionTask(with: request) { result, error in
            if let result = result {
                self.latest = result.bestTranscription.formattedString
                if result.isFinal { print(self.latest); exit(0) }
            }
            if let error = error {
                if !self.latest.isEmpty { print(self.latest); exit(0) }
                fail(error.localizedDescription)
            }
        }
        DispatchQueue.global().async {
            _ = FileHandle.standardInput.availableData
            DispatchQueue.main.async { self.finish() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+55) { self.finish() }
    }

    func finish() {
        if ended { return }
        ended = true
        audio.stop()
        request.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now()+3) { print(self.latest); exit(0) }
    }
}

if args[1] == "events" {
    let store = EKEventStore()
    let complete: (Bool, Error?) -> Void = { allowed, _ in
        guard allowed else { fail("请在系统设置中授权访问日历") }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 7, to: start)!
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let items: [[String:Any]] = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map {
            ["title": $0.title ?? "日程", "time": $0.startDate.timeIntervalSince1970 * 1000,
             "end": $0.endDate.timeIntervalSince1970 * 1000, "allDay": $0.isAllDay,
             "calendar": $0.calendar.title, "place": $0.location ?? ""]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items) else { fail("无法读取日历") }
        FileHandle.standardOutput.write(data)
        exit(0)
    }
    if #available(macOS 14.0, *) { store.requestFullAccessToEvents(completion: complete) }
    else { store.requestAccess(to: .event, completion: complete) }
    dispatchMain()
}
if args[1] == "transcribe" && args.count == 3 {
    let file = URL(fileURLWithPath: args[2])
    var task: SFSpeechRecognitionTask?
    SFSpeechRecognizer.requestAuthorization { status in
        guard status == .authorized, let recognizer = SFSpeechRecognizer(locale: Locale(identifier:"zh-CN")),
              recognizer.supportsOnDeviceRecognition else { fail("需要授权并安装本机中文语音识别") }
        let request = SFSpeechURLRecognitionRequest(url:file)
        request.requiresOnDeviceRecognition = true
        task = recognizer.recognitionTask(with: request) { result, error in
            if let result = result, result.isFinal {
                task?.finish()
                print(result.bestTranscription.formattedString)
                exit(0)
            }
            if let error = error { fail(error.localizedDescription) }
        }
    }
    dispatchMain()
}

if args[1] == "listen" {
    let dictation = Dictation()
    SFSpeechRecognizer.requestAuthorization { status in
        guard status == .authorized else { fail("请在系统设置中允许语音识别") }
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            if !granted { fail("请在系统设置中允许麦克风") }
            DispatchQueue.main.async { dictation.listen() }
        }
    }
    dispatchMain()
}
if args[1] == "voices" {
    for voice in AVSpeechSynthesisVoice.speechVoices() where voice.language.hasPrefix("zh") {
        print(voice.name)
    }
    exit(0)
}
guard args.count >= 3, let app = NSRunningApplication.runningApplications(withBundleIdentifier: args[2]).first else {
    fail("请先打开指定应用")
}
app.activate(options: [])
Thread.sleep(forTimeInterval: 0.35)
guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { fail("请先切换到目标应用") }
let pid = app.processIdentifier
if args[1] == "windows" {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] ?? []
    for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == pid {
        print(window[kCGWindowName as String] ?? "", window[kCGWindowBounds as String] ?? "")
    }
    exit(0)
}
guard AXIsProcessTrusted() else { fail("请在系统设置中允许辅助功能权限") }
if args[1] == "click", args.count == 5, let x = Double(args[3]), let y = Double(args[4]) {
    let point = CGPoint(x:x,y:y)
    var element: AXUIElement?
    var owner: pid_t = 0
    AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(x),Float(y),&element)
    guard let target = element, AXUIElementGetPid(target,&owner) == .success, owner == pid else { fail("坐标超出目标应用") }
    for type in [CGEventType.leftMouseDown,.leftMouseUp] {
        CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:.left)?.post(tap:.cghidEventTap)
    }
} else if args[1] == "type", args.count == 4 {
    for char in args[3] {
        let units = Array(String(char).utf16)
        for down in [true,false] {
            let event = CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:down)
            event?.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
            event?.postToPid(pid)
        }
    }
} else if args[1] == "new" {
    for down in [true,false] {
        let event = CGEvent(keyboardEventSource:nil,virtualKey:45,keyDown:down)
        event?.flags = .maskCommand
        event?.postToPid(pid)
    }
} else { fail("未知操作") }
print("已执行")
