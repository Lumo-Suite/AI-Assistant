import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'office_robot.dart';

class OfficeRobotPage extends StatefulWidget {
  const OfficeRobotPage({super.key, required this.text, this.open});
  final String text;
  final http.Client Function()? open;
  @override
  State<OfficeRobotPage> createState() => _OfficeRobotPageState();
}

class _OfficeRobotPageState extends State<OfficeRobotPage> {
  final address = TextEditingController(), secret = TextEditingController();
  OfficeRobot robot = OfficeRobot.feishu;
  late final AppLifecycleListener life;
  RobotMessage? preview;
  RobotReceipt? receipt;
  String? error;
  bool busy = false;
  http.Client? client;
  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(
      onHide: () {
        if (mounted) setState(clear);
      },
    );
  }

  void clear() {
    address.clear();
    secret.clear();
    preview = null;
    error = null;
  }

  @override
  void dispose() {
    life.dispose();
    address.dispose();
    secret.dispose();
    client?.close();
    super.dispose();
  }

  void review() {
    FocusScope.of(context).unfocus();
    setState(() {
      try {
        preview = RobotMessage(robot, address.text, secret.text, widget.text);
        error = null;
      } on FormatException catch (e) {
        error = e.message;
      }
    });
  }

  Future<void> send() async {
    final message = preview;
    if (busy ||
        receipt != null ||
        message == null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    setState(() {
      busy = true;
      clear();
    });
    var outcome = RobotReceipt.uncertain;
    try {
      final channel = client = widget.open?.call() ?? http.Client();
      outcome = await message.send(channel, DateTime.now());
    } catch (_) {
      // An interrupted response cannot prove that the message was rejected.
    } finally {
      client?.close();
      client = null;
      if (mounted) {
        setState(() {
          busy = false;
          receipt = outcome;
        });
      }
    }
  }

  Widget field(TextEditingController controller, String label) => TextField(
    controller: controller,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    autofillHints: null,
    decoration: InputDecoration(labelText: label),
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('群机器人'),
        automaticallyImplyLeading: !busy,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 36),
              children: [
                if (busy) ...[
                  const LinearProgressIndicator(),
                  const Text('正在等待平台回执'),
                ] else if (receipt case final result?) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(switch (result) {
                      RobotReceipt.accepted => LucideIcons.circleCheck,
                      RobotReceipt.queued => LucideIcons.clock,
                      _ => LucideIcons.triangleAlert,
                    }),
                    title: Text(robot.label),
                    subtitle: Text(result.label),
                  ),
                  FilledButton.icon(
                    icon: const Icon(LucideIcons.check),
                    label: const Text('关闭'),
                    onPressed: () => Navigator.pop(context),
                  ),
                ] else if (preview case final draft?) ...[
                  Text(
                    draft.target,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('地址指纹 · ${draft.fingerprint}'),
                  const Divider(height: 28),
                  SelectableText(draft.text),
                  const Divider(height: 28),
                  Text(switch (robot) {
                    OfficeRobot.teams => '无法从地址确认最终收件人。请核对工作流的目标频道和其他操作。',
                    OfficeRobot.slack =>
                      '将发送到此 Webhook 绑定的 Slack 频道。请先核对频道和成员。',
                    _ => '将向该机器人所在群的所有成员发送以上内容。',
                  }),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: send,
                    icon: const Icon(LucideIcons.send),
                    label: const Text('确认发送一次'),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() => preview = null),
                    icon: const Icon(LucideIcons.pencil),
                    label: const Text('修改目标'),
                  ),
                ] else ...[
                  DropdownButtonFormField<OfficeRobot>(
                    initialValue: robot,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '平台'),
                    items: [
                      for (final option in OfficeRobot.values)
                        DropdownMenuItem(
                          value: option,
                          child: Text(option.label),
                        ),
                    ],
                    onChanged: (next) {
                      if (next != null && next != robot) {
                        setState(() {
                          clear();
                          robot = next;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  field(address, switch (robot) {
                    OfficeRobot.teams => 'Workflows 地址（Anyone）',
                    OfficeRobot.slack => 'Incoming Webhook 地址',
                    _ => '机器人 Webhook 地址',
                  }),
                  if (robot.supportsSigning) ...[
                    const SizedBox(height: 16),
                    field(secret, '加签密钥（可选）'),
                  ],
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    icon: const Icon(LucideIcons.eye),
                    label: const Text('核对目标和正文'),
                    onPressed: review,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
