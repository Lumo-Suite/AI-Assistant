import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'knowledge.dart';
import 'planner.dart';
import 'project_plan.dart';

class ProjectPage extends StatefulWidget {
  const ProjectPage({super.key, required this.body, required this.existing});
  final String body;
  final List<Deadline> existing;
  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> {
  late String input = widget.body;
  DateTime first = day(DateTime.now());
  List<Deadline> preview = [];
  String? error;

  void reset() {
    preview = [];
    error = null;
  }

  void prepare() {
    setState(() {
      reset();
      try {
        preview = splitProject(input, first, widget.existing);
      } on FormatException catch (e) {
        error = e.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('拆分任务')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextFormField(
                initialValue: input,
                minLines: 4,
                maxLines: 9,
                decoration: const InputDecoration(
                  labelText: '每行一项',
                  hintText: '2026-12-20 核对需求\n准备样稿\n交付验收',
                ),
                onChanged: (s) => setState(() {
                  input = s;
                  reset();
                }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('起始日 · ${isoDay(first)}'),
                trailing: const Icon(LucideIcons.calendarDays),
                onTap: () async {
                  final picked = await chooseDay(context, first);
                  if (mounted && picked != null) {
                    setState(() {
                      first = picked;
                      reset();
                    });
                  }
                },
              ),
              OutlinedButton.icon(
                onPressed: prepare,
                icon: const Icon(LucideIcons.listChecks),
                label: const Text('预览排期'),
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              for (final row in preview)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(row.action),
                  subtitle: Text('${isoDay(row.due)} · 提前 3 天提醒'),
                  trailing: IconButton(
                    tooltip: '排除任务',
                    icon: const Icon(LucideIcons.x),
                    onPressed: () => setState(() => preview.remove(row)),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    bottomNavigationBar: preview.isEmpty
        ? null
        : SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                icon: const Icon(LucideIcons.plus),
                label: Text('加入项目 · ${preview.length}'),
                onPressed: () => Navigator.pop(context, preview),
              ),
            ),
          ),
  );
}
