import 'dart:convert';

import 'package:crypto/crypto.dart';

const _targets = {
  'android': 'Android APK',
  'ios': 'iOS',
  'macos': 'macOS',
  'node': 'Node',
};

typedef BuildFailure = ({
  String id,
  String project,
  String target,
  DateTime ended,
});
typedef _Report = ({DateTime seen, List<BuildFailure> failures});

class BuildFeed {
  final _reports = <String, _Report>{};

  List<BuildFailure> active(DateTime now) => [
    for (final report in _reports.values)
      if (!report.seen.isAfter(now) &&
          now.difference(report.seen) < const Duration(seconds: 20))
        ...report.failures,
  ];

  void disconnect(String device) => _reports.remove(device);

  // The desktop sends newest first. Only the last executed build for each
  // target matters. A rejected request has no build progress and resolves nothing.
  bool update(String device, Map<String, dynamic> state, DateTime now) {
    final recent = state['recent'], project = state['project'];
    if (state['personal'] != false || project is! String || recent is! List) {
      disconnect(device);
      return false;
    }
    final seen = <String>{};
    final failures = <BuildFailure>[];
    for (final job in recent.take(15)) {
      if (job is! Map || job['type'] != 'build') continue;
      final target = _targets[job['target']];
      final id = job['taskId'], ended = job['ended'], steps = job['steps'];
      if (target == null ||
          id is! String ||
          id.isEmpty ||
          id.length > 128 ||
          ended is! int ||
          ended <= 0 ||
          ended > 8640000000000000 ||
          steps is! List ||
          steps.isEmpty ||
          !const ['构建失败', '构建通过'].contains(job['status'])) {
        continue;
      }
      if (!seen.add(target) || job['status'] == '构建通过') continue;
      failures.add((
        id: sha256.convert(utf8.encode(jsonEncode([device, id]))).toString(),
        project: String.fromCharCodes(
          project.replaceAll(RegExp(r'\s+'), ' ').runes.take(100),
        ),
        target: target,
        ended: DateTime.fromMillisecondsSinceEpoch(ended),
      ));
    }
    final old = _reports[device]?.failures ?? const <BuildFailure>[];
    _reports[device] = (seen: now, failures: failures);
    return failures.any((f) => !old.contains(f));
  }
}
