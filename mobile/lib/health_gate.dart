import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'care.dart';
import 'care_page.dart';
import 'health_access.dart';
import 'lab_page.dart';
import 'ledger.dart' show passwordDialog;
import 'medical_history.dart';
import 'memory_store.dart';

enum HealthSection {
  plans('健康计划与记录'),
  labs('体检报告'),
  history('家庭健康档案'),
  privacy('成员隐私');

  const HealthSection(this.label);
  final String label;
}

class HealthGate extends StatefulWidget {
  const HealthGate(this.section, {super.key, this.locks, this.care, this.labs});
  final HealthSection section;
  final HealthLocks? locks;
  final MemoryStore? care;
  final FileMemoryStore? labs;
  @override
  State<HealthGate> createState() => _HealthGateState();
}

class _HealthGateState extends State<HealthGate> {
  late final locks = widget.locks ?? HealthLocks();
  late final care = widget.care ?? careStore();
  late final labs = widget.labs ?? DeviceMemoryStore(name: 'assistant.lab.v1');
  bool get managing => widget.section == HealthSection.privacy;
  Set<String> members = {}, protected = {};
  HealthAccess? access;
  bool busy = true;
  bool prompting = false;
  String? error;
  int generation = 0;
  late final AppLifecycleListener lifecycle;
  (String, PlatformFile)? pending;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onHide: hide);
    load();
  }

  void hide() {
    if (access != null && access!.name == null) return;
    generation++;
    pending = null;
    access?.close();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).popUntil((r) => r == route);
    }
    setState(() {
      access = null;
      prompting = false;
      busy = false;
      error = null;
    });
  }

  @override
  void dispose() {
    access?.close();
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final token = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final names = (await locks.read()).keys.toSet();
      final all = {...names};
      if (managing) {
        all.addAll((await care.read()).map((r) => Care.decode(r).owner.trim()));
        all.addAll((await labs.read()).map((r) => r.source.trim()));
      }
      final session = !managing && names.isEmpty ? await locks.open() : null;
      if (!mounted || token != generation) return;
      members = all;
      protected = names;
      access = session;
    } catch (_) {
      if (mounted && token == generation) error = '成员设置读取失败，请重试';
    } finally {
      if (mounted && token == generation) setState(() => busy = false);
    }
  }

  Future<void> choose(String? name) async {
    if (busy) return;
    final token = ++generation;
    bool active() => mounted && token == generation;
    setState(() {
      busy = true;
      prompting = name != null;
      error = null;
    });
    try {
      final create = managing && !protected.contains(name);
      String? password;
      if (name != null) {
        password = await passwordDialog(
          context,
          create
              ? '为$name设置成员密码'
              : managing
              ? '解除$name的保护，记录将对本机用户可见'
              : '解锁$name',
          create: create,
        );
        if (!active() || password == null) return;
        setState(() => prompting = false);
      }
      if (create) {
        await locks.protect(name!, password!, active);
      } else {
        final session = await locks.open(name: name, password: password);
        if (!active()) return;
        if (!managing) {
          access = session;
          if (pending?.$1 != name) pending = null;
          return;
        }
        await session.removePassword();
      }
      if (active()) await load();
    } catch (e) {
      if (active()) error = e is FormatException ? e.message : '操作未完成，请重试';
    } finally {
      if (active()) {
        setState(() {
          prompting = false;
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = access;
    if (session != null) {
      final opened = generation;
      final plans = session.plans(care);
      final reports = session.reports(labs);
      return switch (widget.section) {
        HealthSection.plans => CarePage(
          store: plans,
          alertStore: care,
          member: session.name,
        ),
        HealthSection.labs => LabPage(
          store: reports,
          member: session.name,
          initialFile: pending?.$2,
          isCurrent: () => mounted && access == session && generation == opened,
          onReturn: (file) {
            // The system picker may hide the app. Resume only after this member unlocks again.
            if (mounted &&
                session.name != null &&
                access == null &&
                generation == opened + 1) {
              setState(() => pending = (session.name!, file));
            }
          },
        ),
        HealthSection.history => MedicalHistory(
          care: plans,
          labs: reports,
          member: session.name,
        ),
        HealthSection.privacy => throw StateError('Unexpected privacy session'),
      };
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.section.label)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (busy && !prompting) const LinearProgressIndicator(),
                if (error != null)
                  ListTile(
                    title: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: '刷新',
                      icon: const Icon(LucideIcons.refreshCw),
                      onPressed: busy ? null : load,
                    ),
                  ),
                if (managing) const Text('密码保护同名成员的本机记录。成员名称和待办总数仍可见。'),
                if (managing && members.isEmpty && !busy && error == null)
                  const ListTile(title: Text('暂无成员记录')),
                if (!managing)
                  ListTile(
                    leading: const Icon(LucideIcons.users),
                    title: const Text('未加锁的成员'),
                    onTap: busy ? null : () => choose(null),
                  ),
                for (final name in members)
                  ListTile(
                    leading: Icon(
                      protected.contains(name)
                          ? LucideIcons.lock
                          : LucideIcons.lockOpen,
                    ),
                    title: Text(name),
                    subtitle: pending?.$1 == name
                        ? const Text('解锁后继续导入')
                        : null,
                    trailing: managing
                        ? Text(protected.contains(name) ? '解除密码' : '设置密码')
                        : const Icon(LucideIcons.chevronRight),
                    onTap: busy ? null : () => choose(name),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
