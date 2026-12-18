import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:speech_to_text/speech_to_text.dart';

abstract interface class MeetingSpeech {
  Future<void> start(void Function(String) result, void Function(String?) end);
  Future<void> stop();
  Future<void> cancel();
}

class DeviceSpeech implements MeetingSpeech {
  DeviceSpeech({this.locale});
  final String? locale;
  final client = SpeechToText();
  bool cancelled = false, stopping = false;
  @override
  Future<void> start(
    void Function(String) result,
    void Function(String?) end,
  ) async {
    final allowed = await client.initialize();
    if (cancelled || stopping) return;
    if (!allowed) {
      end('无法使用麦克风或语音识别，请检查系统授权');
      return;
    }
    client.errorListener = (_) => end('语音识别失败，请检查设备语言和权限');
    client.statusListener = (status) {
      if (status == SpeechToText.doneStatus) end(null);
    };
    await client.listen(
      onResult: (r) {
        if (!cancelled) result(r.recognizedWords);
      },
      listenOptions: SpeechListenOptions(
        localeId: locale,
        onDevice: true,
        cancelOnError: true,
        listenMode: ListenMode.dictation,
        listenFor: const Duration(minutes: 2),
      ),
    );
    if (cancelled || stopping) await client.cancel();
  }

  @override
  Future<void> stop() async {
    stopping = true;
    if (client.isAvailable) await client.stop();
  }

  @override
  Future<void> cancel() async {
    cancelled = true;
    client.errorListener = null;
    client.statusListener = null;
    if (client.isAvailable) await client.cancel();
  }
}

class Dictation extends StatefulWidget {
  const Dictation({super.key, required this.speech, this.translation = false});
  final bool translation;
  final MeetingSpeech speech;
  @override
  State<Dictation> createState() => _DictationState();
}

class _DictationState extends State<Dictation> with WidgetsBindingObserver {
  String words = '';
  String? error;
  bool consent = false, finished = false;
  Timer? timeout;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void end(String? message) {
    timeout?.cancel();
    if (!mounted || finished) return;
    setState(() {
      finished = true;
      error = message;
    });
  }

  Future<void> start() async {
    if (consent) return;
    setState(() => consent = true);
    timeout = Timer(const Duration(seconds: 125), () => cancel('已达到本次录入时限'));
    try {
      await widget.speech.start((value) {
        if (mounted && !finished) setState(() => words = value.trim());
      }, end);
    } catch (_) {
      end('设备暂不支持语音转写');
    }
  }

  Future<void> stop() async {
    try {
      await widget.speech.stop();
      if (!mounted || finished) return;
      timeout?.cancel();
      timeout = Timer(const Duration(seconds: 2), () => end(null));
    } catch (_) {
      cancel('录入中断');
    }
  }

  void cancel(String reason) {
    end(reason);
    unawaited(widget.speech.cancel().catchError((_) {}));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (consent &&
        !finished &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached)) {
      cancel('已暂停录入');
    }
  }

  @override
  void dispose() {
    timeout?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (consent) unawaited(widget.speech.cancel().catchError((_) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      !consent
          ? widget.translation
                ? '已获得说话人同意？'
                : '参会人已同意录音转写？'
          : finished
          ? '核对转写'
          : '正在录入',
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!consent) const Text('将启用麦克风并请求设备端语音识别。应用不保存录音。'),
          if (words.isNotEmpty) SelectableText(words),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (finished && words.isEmpty && error == null) const Text('未识别到文字'),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(consent ? '丢弃' : '取消'),
      ),
      if (!consent)
        FilledButton.icon(
          onPressed: start,
          icon: const Icon(LucideIcons.mic),
          label: const Text('已获同意，开始'),
        )
      else if (!finished)
        FilledButton.icon(
          onPressed: stop,
          icon: const Icon(LucideIcons.square),
          label: const Text('停止'),
        )
      else if (words.isNotEmpty)
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, words),
          icon: const Icon(LucideIcons.check),
          label: Text(widget.translation ? '使用原文' : '追加到笔记'),
        ),
    ],
  );
}
