import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'agenda.dart';

Future<DateTime?> chooseDay(BuildContext context, DateTime initial) =>
    showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2200, 12, 31),
    );

class WeekStrip extends StatelessWidget {
  const WeekStrip({
    super.key,
    required this.selected,
    required this.today,
    required this.marked,
    required this.choose,
  });
  final DateTime selected, today;
  final Set<DateTime> marked;
  final ValueChanged<DateTime> choose;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final monday = day(selected, 1 - selected.weekday);
    Widget cell(DateTime date) {
      final current = date == selected;
      final ink = current
          ? scheme.onPrimary
          : date == today
          ? scheme.primary
          : scheme.onSurface;
      final visible = date.year >= 2000 && date.year <= 2200;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Semantics(
            selected: current,
            label:
                '${date.year}年${label(date)}${marked.contains(date) ? ' 有待办' : ''}',
            child: Material(
              color: current
                  ? scheme.primary
                  : date == today
                  ? scheme.primaryContainer
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                key: ValueKey(date),
                borderRadius: BorderRadius.circular(8),
                onTap: visible ? () => choose(date) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    children: [
                      Text(
                        '一二三四五六日'[date.weekday - 1],
                        style: TextStyle(
                          fontSize: 12,
                          color: current ? ink : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 3),
                      FittedBox(
                        child: Text(
                          '${date.day}',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: ink,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Container(
                        width: 4,
                        height: 4,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: marked.contains(date)
                              ? ink
                              : Colors.transparent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    void shift(int offset) {
      final d = day(selected, offset);
      if (d.year >= 2000 && d.year <= 2200) choose(d);
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.zero,
                  foregroundColor: scheme.onSurface,
                ),
                onPressed: () async {
                  final date = await chooseDay(context, selected);
                  if (date != null && context.mounted) choose(date);
                },
                icon: const Icon(LucideIcons.calendarDays, size: 19),
                label: Text(
                  '${selected.year}年${selected.month}月',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 17,
                  ),
                ),
              ),
            ),

            if (selected != today)
              TextButton(
                onPressed: () => choose(today),
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  padding: EdgeInsets.zero,
                ),
                child: const Text('今天'),
              ),
            IconButton(
              tooltip: '上一周',
              onPressed: () => shift(-7),
              icon: const Icon(LucideIcons.chevronLeft, size: 20),
            ),
            IconButton(
              tooltip: '下一周',
              onPressed: () => shift(7),
              icon: const Icon(LucideIcons.chevronRight, size: 20),
            ),
          ],
        ),
        GestureDetector(
          onHorizontalDragEnd: (e) {
            final speed = e.primaryVelocity ?? 0;
            if (speed.abs() > 160) shift(speed < 0 ? 7 : -7);
          },
          child: Row(
            children: [for (int i = 0; i < 7; i++) cell(day(monday, i))],
          ),
        ),
      ],
    );
  }
}

class DateActions extends StatelessWidget {
  const DateActions({super.key, required this.date, required this.choose});
  final DateTime date;
  final ValueChanged<DateTime> choose;
  @override
  Widget build(BuildContext context) {
    final now = day(DateTime.now());
    return Wrap(
      spacing: 6,
      children: [
        for (final d in [now, day(now, 1)])
          TextButton(
            onPressed: () => choose(d),
            child: Text(relativeDay(d, now)),
          ),
        TextButton.icon(
          icon: const Icon(LucideIcons.calendarDays, size: 17),
          onPressed: () async {
            final result = await chooseDay(context, date);
            if (result != null && context.mounted) choose(result);
          },
          label: Text('${date.year}年${label(date)}'),
        ),
      ],
    );
  }
}

class PlanSheet extends StatefulWidget {
  const PlanSheet({
    super.key,
    required this.initialDate,
    required this.name,
    required this.existing,
  });
  final DateTime initialDate;
  final String name;
  final List<Entry> existing;
  @override
  State<PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends State<PlanSheet> {
  late DateTime date = widget.initialDate;
  late final items = templates[widget.name]!;
  late final selected = items.toSet();
  @override
  Widget build(BuildContext context) {
    final used = widget.existing
        .where((e) => e.date == date)
        .map((e) => e.title)
        .toSet();
    final add = selected.difference(used);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.name, style: Theme.of(context).textTheme.titleLarge),
            DateActions(date: date, choose: (d) => setState(() => date = d)),
            const Divider(),
            for (final item in items)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(item),
                subtitle: used.contains(item) ? const Text('已添加') : null,
                value: used.contains(item) || selected.contains(item),
                onChanged: used.contains(item)
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          selected.add(item);
                        } else {
                          selected.remove(item);
                        }
                      }),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: add.isEmpty
                  ? null
                  : () => Navigator.pop(context, [
                      for (final item in items)
                        if (add.contains(item)) Entry(item, date),
                    ]),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: Text(add.isEmpty ? '没有可添加的事项' : '添加 ${add.length} 项'),
            ),
          ],
        ),
      ),
    );
  }
}

class Editor extends StatefulWidget {
  const Editor({
    super.key,
    this.entry,
    required this.initial,
    required this.initialDate,
  });
  final Entry? entry;
  final String initial;
  final DateTime initialDate;
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  late DateTime date = widget.entry?.date ?? widget.initialDate;
  late final text = TextEditingController(
    text: widget.entry?.title ?? widget.initial,
  );
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 18,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.entry == null ? '新建事项' : '编辑事项',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (widget.entry != null)
                IconButton(
                  tooltip: '删除',
                  icon: Icon(
                    LucideIcons.trash2,
                    size: 19,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => Navigator.pop(
                    context,
                    Entry('', date, id: widget.entry!.id),
                  ),
                ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(LucideIcons.x, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: text,
            autofocus: true,
            minLines: 2,
            maxLines: 7,
            decoration: const InputDecoration(hintText: '事项内容'),
          ),
          DateActions(date: date, choose: (d) => setState(() => date = d)),
          ValueListenableBuilder(
            valueListenable: text,
            builder: (ctx, value, _) => FilledButton.icon(
              onPressed: value.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(
                      context,
                      Entry(
                        value.text.trim(),
                        date,
                        id: widget.entry?.id,
                        done: widget.entry?.done ?? false,
                      ),
                    ),
              icon: const Icon(LucideIcons.check, size: 18),
              label: const Text('保存'),
            ),
          ),
        ],
      ),
    ),
  );
}
