import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/career.dart';
import 'package:ai_assistant/job_post.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_test/flutter_test.dart';

void main() =>
    test('live Greenhouse post and saved private follow-up', checkJob);

Future<void> checkJob() async {
  final client = http.Client();
  try {
    final post = await fetchJob(
      client,
      'https://job-boards.greenhouse.io/gitlab/jobs/8962191002',
    );
    const terms = ['Go', 'Kubernetes', 'Docker', 'PostgreSQL'];
    if (!terms.every(post.description.contains)) {
      throw StateError('Posting changed');
    }
    const resume = 'Go backend development\nDocker and PostgreSQL';
    final evidence = matchResume(resume, terms.join(','));
    final today = day(DateTime.now());
    final result = jobReview(
      title: post.title,
      source: post.link,
      evidence: evidence,
      date: today,
      follow: day(today, 2),
    );
    final m = Memory(
      subject: Subject.career,
      title: '测试简历',
      body: resume,
      date: today,
      allowed: false,
      reminderOnly: true,
      activities: [result.history],
      deadlines: [result.follow!],
    );
    final saved = Memory.decode(jsonDecode(jsonEncode(m)));
    if (evidence.map((e) => e.line).join(',') != '1,null,2,2' ||
        saved.searchable ||
        !saved.reminderOnly ||
        saved.deadlines.single.alert != day(today, 2) ||
        !saved.activities.single.detail.contains(post.link)) {
      throw StateError('Review mismatch');
    }
    stdout.writeln(saved.activities.single.detail);
    stdout.writeln(saved.deadlines.single.alert);
  } finally {
    client.close();
  }
}
