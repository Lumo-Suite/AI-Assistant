import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'dictation.dart';

enum TravelLanguage {
  zh('中文', 'zh_CN'),
  en('英语', 'en_US'),
  ja('日语', 'ja_JP'),
  ko('韩语', 'ko_KR'),
  fr('法语', 'fr_FR'),
  de('德语', 'de_DE'),
  es('西班牙语', 'es_ES'),
  it('意大利语', 'it_IT');

  const TravelLanguage(this.label, this.locale);
  final String label, locale;
}

const _translation = MethodChannel('assistant/translation');

Future<List<String>> translateGuide(List<String> paragraphs) async {
  const languages = {'source': 'en', 'target': 'zh'};
  final status = await _translation.invokeMethod<String>(
    'availability',
    languages,
  );
  if (status != 'installed') {
    throw FormatException(
      status == 'unsupported' ? '设备不支持英译中' : '英译中语言包未就绪，请先在旅行翻译中准备语言包',
    );
  }
  final result = <String>[];
  var batch = <String>[];
  var size = 0;
  Future<void> send() async {
    final translated = await _translation.invokeListMethod<String>(
      'translate',
      {...languages, 'lines': batch},
    );
    if (translated == null ||
        translated.length != batch.length ||
        translated.any((line) => line.trim().isEmpty)) {
      throw const FormatException('译文不完整，请重试');
    }
    result.addAll(translated);
    batch = [];
    size = 0;
  }

  for (final line in paragraphs) {
    if (line.length > 4000) throw const FormatException('单段原文超过 4000 字');
    if (size + line.length > 4000 || batch.length == 60) await send();
    batch.add(line);
    size += line.length;
  }
  if (batch.isNotEmpty) await send();
  return result;
}

class TravelTranslate extends StatefulWidget {
  const TravelTranslate({
    super.key,
    this.country,
    this.attach = false,
    this.speech,
    this.initial = '',
    this.image,
  });
  final String? country;
  final bool attach;
  final MeetingSpeech? speech;
  final String initial;
  final Future<Uint8List?> Function()? image;
  @override
  State<TravelTranslate> createState() => _TravelTranslateState();
}

class _TravelTranslateState extends State<TravelTranslate> {
  late final original = TextEditingController(text: widget.initial);
  late TravelLanguage source = switch (widget.country) {
    'JP' => TravelLanguage.ja,
    'KR' => TravelLanguage.ko,
    'FR' => TravelLanguage.fr,
    'DE' => TravelLanguage.de,
    'ES' => TravelLanguage.es,
    'IT' => TravelLanguage.it,
    _ => TravelLanguage.en,
  };
  TravelLanguage target = TravelLanguage.zh;
  List<(String, String)> pairs = [];
  String? error;
  String? model;
  bool confirmingDownload = false;
  static const translation = _translation;
  Future<void> checkModel() => run(() async {
    final args = {'source': source.name, 'target': target.name};
    model = null;
    var status = await translation.invokeMethod<String>('availability', args);
    if (!mounted) return;
    if (status == 'download') {
      setState(() => confirmingDownload = true);
      final download = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text('${source.label} → ${target.label}'),
          content: const Text('离线语言包尚未就绪。下载将使用网络和设备存储空间。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('暂不下载'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(LucideIcons.download),
              label: const Text('准备语言包'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      setState(() => confirmingDownload = false);
      if (download == true) {
        await translation.invokeMethod<bool>('prepare', args);
        status = await translation.invokeMethod<String>('availability', args);
      }
    }
    model = switch (status) {
      'installed' => '已可离线翻译',
      'download' => '离线语言包尚未就绪',
      'unsupported' => '设备不支持这组语言',
      _ => '暂时无法确认语言包状态',
    };
  });
  bool busy = false, menu = false;
  @override
  void dispose() {
    original.dispose();
    super.dispose();
  }

  void reset() {
    pairs = [];
    error = null;
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } on PlatformException catch (e) {
      error = e.message ?? '设备暂不支持所选语言';
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = '设备处理失败，请核对权限和语言包';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void append(String words) {
    if (!mounted) return;
    final next = [
      original.text.trim(),
      words.trim(),
    ].where((s) => s.isNotEmpty).join('\n');
    if (next.length > 4000) throw const FormatException('追加后超过 4000 字，请分段录入');
    original.text = next;
    reset();
  }

  Future<void> voice() async {
    FocusScope.of(context).unfocus();
    final text = await showDialog<String>(
      context: context,
      builder: (_) => Dictation(
        speech: widget.speech ?? DeviceSpeech(locale: source.locale),
        translation: true,
      ),
    );
    if (mounted && text != null) await run(() async => append(text));
  }

  Future<Uint8List?> pick() async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return null;
    final file = files.single;
    if ((await file.length() ?? 0) > 16 * 1024 * 1024) {
      throw const FormatException('图片不能超过 16 MB');
    }
    return file.readAsBytes();
  }

  Future<void> image() => run(() async {
    final bytes = await (widget.image ?? pick)();
    if (!mounted || bytes == null) return;
    if (bytes.isEmpty || bytes.length > 16 * 1024 * 1024) {
      throw const FormatException('请选择 16 MB 以内的有效图片');
    }
    final text = await const MethodChannel(
      'assistant/receipt',
    ).invokeMethod<String>('travel', {'bytes': bytes, 'language': source.name});
    if (text == null || text.trim().isEmpty) {
      throw const FormatException('没有识别到文字，请核对语种和图片');
    }
    append(text);
  });
  Future<void> translate() => run(() async {
    final input = original.text.trim();
    final lines = menu
        ? input
              .split('\n')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList()
        : [input];
    if (input.isEmpty || input.length > 4000 || lines.length > 60) {
      throw const FormatException('每次最多翻译 4000 字、60 行菜单');
    }
    model = null;
    final translated = await translation.invokeListMethod<String>('translate', {
      'source': source.name,
      'target': target.name,
      'lines': lines,
    });
    if (translated == null ||
        translated.length != lines.length ||
        translated.any((s) => s.trim().isEmpty)) {
      throw const FormatException('译文不完整，请重试');
    }
    pairs = [for (final (i, s) in lines.indexed) (s, translated[i])];
  });
  Widget language(bool from) => Expanded(
    child: DropdownButtonFormField<TravelLanguage>(
      key: ValueKey((from, source, target)),
      initialValue: from ? source : target,
      isExpanded: true,
      decoration: InputDecoration(labelText: from ? '原文' : '译文'),
      items: [
        for (final lang in TravelLanguage.values)
          DropdownMenuItem(
            value: lang,
            child: Text(lang.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: busy
          ? null
          : (v) => setState(() {
              if (v == null) return;
              if (from) {
                if (target == v) target = source;
                source = v;
              } else {
                if (source == v) source = target;
                target = v;
              }
              model = null;
              reset();
            }),
    ),
  );
  String get output => pairs.map((p) => p.$2).join('\n');
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('旅行翻译'),
      actions: [
        IconButton(
          tooltip: '清空',
          onPressed: busy
              ? null
              : () => setState(() {
                  original.clear();
                  reset();
                }),
          icon: const Icon(LucideIcons.eraser),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              Row(
                children: [
                  language(true),
                  IconButton(
                    tooltip: '交换语言',
                    icon: const Icon(LucideIcons.arrowLeftRight),
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            final previous = source;
                            source = target;
                            target = previous;
                            model = null;
                            if (pairs.isNotEmpty) original.text = output;
                            reset();
                          }),
                  ),
                  language(false),
                ],
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: busy ? null : checkModel,
                  icon: const Icon(LucideIcons.hardDriveDownload),
                  label: Text(model ?? '离线语言包'),
                ),
              ),
              TextField(
                controller: original,
                enabled: !busy,
                minLines: 4,
                maxLines: 10,
                maxLength: 4000,
                decoration: const InputDecoration(labelText: '待翻译原文'),
                onChanged: (_) => setState(reset),
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(LucideIcons.mic),
                    label: const Text('语音'),
                    onPressed: busy ? null : voice,
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(LucideIcons.image),
                    label: const Text('图片'),
                    onPressed: busy ? null : image,
                  ),
                  FilterChip(
                    avatar: const Icon(LucideIcons.utensils, size: 16),
                    label: const Text('逐行菜单'),
                    selected: menu,
                    onSelected: busy
                        ? null
                        : (v) => setState(() {
                            menu = v;
                            reset();
                          }),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                icon: const Icon(LucideIcons.languages),
                onPressed: busy || original.text.trim().isEmpty
                    ? null
                    : translate,
                label: const Text('设备翻译'),
              ),
              if (busy && !confirmingDownload) const LinearProgressIndicator(),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (pairs.isNotEmpty) ...[
                for (final p in pairs)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: SelectableText(
                      p.$2,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    subtitle: Text(p.$1),
                  ),
                Wrap(
                  children: [
                    IconButton(
                      tooltip: '复制译文',
                      icon: const Icon(LucideIcons.copy),
                      onPressed: busy
                          ? null
                          : () =>
                                Clipboard.setData(ClipboardData(text: output)),
                    ),
                    if (widget.attach)
                      TextButton.icon(
                        icon: const Icon(LucideIcons.notebookPen),
                        label: const Text('加入离线备注'),
                        onPressed: busy
                            ? null
                            : () => Navigator.pop(
                                context,
                                pairs.map((p) => '${p.$1}\n${p.$2}').join('\n'),
                              ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
