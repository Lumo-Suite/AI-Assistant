import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:http/http.dart' as http;

import 'actions.dart';
import 'agenda.dart';
import 'career.dart';
import 'job_post.dart';
import 'planner.dart';

class CareerPage extends StatefulWidget {
  const CareerPage({super.key, required this.resume, required this.name});
  final String resume, name;
  @override
  State<CareerPage> createState() => _CareerPageState();
}

class _CareerPageState extends State<CareerPage> {
  final job = TextEditingController(), source = TextEditingController();
  String terms = '';
  bool loading = false;
  final client = http.Client();
  @override
  void dispose() {
    client.close();
    job.dispose();
    source.dispose();
    super.dispose();
  }

  Future<void> readPost() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final post = await fetchJob(client, source.text);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(post.title),
          content: SelectableText(post.description),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('使用职位和来源'),
            ),
          ],
        ),
      );
      if (!mounted || ok != true) return;
      job.text = String.fromCharCodes(post.title.runes.take(80));
      source.text = post.link;
      evidence = [];
    } catch (_) {
      error = '无法读取 Greenhouse 公开职位，请检查链接或手动填写';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  List<SkillEvidence> evidence = [];
  String? error;
  DateTime? follow;
  void preview() {
    try {
      final result = matchResume(widget.resume, terms);
      setState(() {
        evidence = result;
        error = null;
      });
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  void apply() {
    try {
      final next = jobReview(
        title: job.text,
        source: source.text,
        evidence: evidence,
        date: DateTime.now(),
        follow: follow,
      );
      Navigator.pop(context, next);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final found = evidence.where((e) => e.line != null).length;
    return Scaffold(
      appBar: AppBar(title: const Text('职位匹配')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 32),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.fileText),
                  title: Text(widget.name),
                ),
                TextField(
                  key: const ValueKey('job'),
                  decoration: const InputDecoration(
                    labelText: '公司与职位',
                    counterText: '',
                  ),
                  maxLength: 80,
                  controller: job,
                  enabled: !loading,
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('jobSource'),
                  decoration: const InputDecoration(
                    labelText: '职位来源或链接',
                    counterText: '',
                  ),
                  maxLength: 300,
                  controller: source,
                  enabled: !loading,
                ),
                TextButton.icon(
                  onPressed: loading ? null : readPost,
                  icon: const Icon(LucideIcons.link),
                  label: Text(loading ? '读取中' : '读取 Greenhouse 职位'),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('requirements'),
                  decoration: const InputDecoration(
                    labelText: '职位要求',
                    hintText: 'Flutter、Dart、项目管理',
                    counterText: '',
                  ),
                  minLines: 2,
                  maxLines: 8,
                  maxLength: 2000,
                  onChanged: (v) => setState(() {
                    terms = v;
                    evidence = [];
                    error = null;
                  }),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(LucideIcons.search),
                  onPressed: preview,
                  label: const Text('比对简历'),
                ),
                if (evidence.isNotEmpty) ...[
                  const Divider(height: 28),
                  Text(
                    '简历提及 $found 项 · 未找到 ${evidence.length - found} 项',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final row in evidence)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        row.line == null
                            ? LucideIcons.circleHelp
                            : LucideIcons.circleCheck,
                      ),
                      title: Text(row.term),
                      subtitle: Text(
                        row.line == null
                            ? '未找到'
                            : '第 ${row.line} 行 · ${row.excerpt}',
                      ),
                    ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(LucideIcons.calendarDays),
                    title: Text(
                      follow == null ? '添加跟进日期' : '跟进 · ${isoDay(follow!)}',
                    ),
                    trailing: follow == null
                        ? null
                        : IconButton(
                            tooltip: '取消跟进',
                            onPressed: () => setState(() => follow = null),
                            icon: const Icon(LucideIcons.x),
                          ),
                    onTap: () async {
                      final selected = await chooseDay(
                        context,
                        follow ?? day(DateTime.now(), 1),
                      );
                      if (mounted && selected != null) {
                        setState(() => follow = selected);
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              FilledButton.icon(
                icon: const Icon(LucideIcons.listPlus),
                onPressed: loading || evidence.isEmpty ? null : apply,
                label: const Text('加入求职历史'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
