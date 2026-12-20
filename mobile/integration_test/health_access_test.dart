import 'dart:convert';

import 'package:ai_assistant/care.dart';
import 'package:ai_assistant/health_access.dart';
import 'package:ai_assistant/health_gate.dart';
import 'package:ai_assistant/lab_report.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'isolate member records, reopen encrypted stores and relock during sharing',
    (t) async {
      const member = '甲', pass = 'qa-members-2026';
      final care = DeviceMemoryStore(name: 'qa.care.access');
      final labs = DeviceMemoryStore(name: 'qa.lab.access');
      final rules = DeviceMemoryStore(name: 'qa.member.access');
      final bytes = utf8.encode('synthetic report');
      final report = LabReport.create(
        owner: member,
        date: DateTime(2026),
        file: 'sample.txt',
        bytes: bytes,
        text: '血红蛋白 151 g/L 115~150',
      );
      final locks = HealthLocks(store: rules);
      Future<void> waitFor(Finder finder, {int count = 1}) async {
        final deadline = DateTime.now().add(const Duration(seconds: 45));
        while (finder.evaluate().length != count &&
            DateTime.now().isBefore(deadline)) {
          await t.pump(const Duration(milliseconds: 150));
        }
        expect(finder, findsNWidgets(count));
        await t.pumpAndSettle();
      }

      Future<void> show(HealthSection section) async {
        await t.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: HealthGate(section, care: care, labs: labs, locks: locks),
          ),
        );
        await waitFor(find.text(member));
      }

      Future<void> authenticate({bool create = false}) async {
        await t.tap(find.text(member));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).first, pass);
        if (create) await t.enterText(find.byType(TextField).last, pass);
        await t.pumpAndSettle();
        await t.tap(find.text('确定'));
      }

      final stores = [care, labs, rules];
      for (final db in stores) {
        expect(await db.read(), isEmpty);
      }
      try {
        await care.write(
          null,
          Care(CareKind.note, '复查甲', member, DateTime(2026)).record(),
        );
        await care.write(
          null,
          Care(CareKind.note, '复查乙', '乙', DateTime(2026)).record(),
        );
        await labs.attach(report, bytes);
        await show(HealthSection.privacy);
        await authenticate(create: true);
        await waitFor(find.text('解除密码'));
        for (final db in stores) {
          await (await openDatabase(
            '${await getDatabasesPath()}/${db.name}.db',
          )).close();
        }
        final public = await locks.open();
        expect((await public.plans(care).read()).single.title, '复查乙');
        expect(await public.reports(labs).read(), isEmpty);
        final private = await locks.open(name: member, password: pass);
        expect(await private.reports(labs).original(report), bytes);
        private.close();
        await show(HealthSection.history);
        await authenticate();
        await waitFor(find.text('复查甲'));
        expect(find.text('复查乙'), findsNothing);
        expect(find.text('sample.txt'), findsOneWidget);
        await t.tap(find.byTooltip('分享健康摘要'));
        await waitFor(find.text('分享健康摘要'));
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          t.binding.handleAppLifecycleStateChanged(state);
        }
        await t.pumpAndSettle();
        expect(find.text('未加锁的成员'), findsOneWidget);
        expect(find.text('复查甲'), findsNothing);
        expect(find.text('分享健康摘要'), findsNothing);
        await show(HealthSection.privacy);
        await authenticate();
        await waitFor(find.text('设置密码'), count: 2);
        expect(await locks.read(), isEmpty);
        expect(await public.plans(care).read(), hasLength(2));
      } finally {
        await t.pumpWidget(const SizedBox());
        for (final db in stores) {
          for (final r in await db.read()) {
            await db.write(r, null);
          }
        }
      }
    },
    skip: !const bool.fromEnvironment('ISOLATED_MEMBER_TEST'),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
