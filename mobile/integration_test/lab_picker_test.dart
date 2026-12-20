import 'dart:io';

import 'package:ai_assistant/health_access.dart';
import 'package:ai_assistant/health_gate.dart';
import 'package:ai_assistant/lab_report.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'system document picker respects the active member and relocks on hide',
    (t) async {
      const member = '甲', pass = 'qa-members-2026';
      final labs = DeviceMemoryStore(name: 'qa.picker.labs');
      final rules = DeviceMemoryStore(name: 'qa.picker.members');
      final locks = HealthLocks(store: rules);
      Future<void> waitFor(Finder finder) async {
        final deadline = DateTime.now().add(const Duration(seconds: 90));
        while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
          await t.pump(const Duration(milliseconds: 150));
        }
        expect(finder, findsOneWidget);
      }

      Future<void> unlock(String password) async {
        await waitFor(find.text(member));
        await t.tap(find.text(member));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), password);
        await t.tap(find.text('确定'));
      }

      expect(await rules.read(), isEmpty);
      expect(await labs.read(), isEmpty);
      try {
        await locks.protect(member, pass, () => true);
        await t.pumpWidget(
          MaterialApp(
            home: HealthGate(HealthSection.labs, locks: locks, labs: labs),
          ),
        );
        await unlock(pass);
        await waitFor(find.text('暂无报告'));
        await t.tap(find.byTooltip('导入报告'));
        if (Platform.isAndroid ||
            const bool.fromEnvironment('IOS_PICKER_BACKGROUND')) {
          await waitFor(find.text('解锁后继续导入'));
          expect(find.text('核对体检报告'), findsNothing);
          expect(find.text('report-qa.txt'), findsNothing);
          await unlock('incorrect-pass');
          await waitFor(find.text('成员密码不正确'));
          expect(await labs.read(), isEmpty);
          expect(find.text('核对体检报告'), findsNothing);
          await unlock(pass);
        }
        await waitFor(find.text('核对体检报告'));
        await t.pump(const Duration(milliseconds: 500));
        expect(find.text('成员 · 甲'), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);
        await t.tap(find.text('报告日期'));
        await t.pump(const Duration(milliseconds: 500));
        await t.tap(find.text('OK'));
        await t.pump(const Duration(milliseconds: 500));
        await t.ensureVisible(find.text('确认并保存'));
        await t.tap(find.text('确认并保存'));
        await waitFor(find.text('report-qa.txt'));
        final stored = (await labs.read()).single;
        final report = LabReport(stored);
        expect(report.member, member);
        expect(report.values.map((v) => v.line), [
          '血红蛋白 151.0 g/L 115.0 ~ 150.0',
          '白细胞 3.2 10^9/L 3.5 ~ 9.5',
        ]);
        expect(report.values.every((v) => v.outside), isTrue);
        expect(
          sha256.convert(await labs.original(stored)).toString(),
          'f8518d0a7998bf87048e4f0c8e2f183c4e4c855691ea676381522fc28d912824',
        );
        expect(await (await locks.open()).reports(labs).read(), isEmpty);
      } finally {
        await t.pumpWidget(const SizedBox());
        for (final db in [labs, rules]) {
          for (final r in await db.read()) {
            await db.write(r, null);
          }
        }
      }
    },
    skip:
        !(Platform.isAndroid || Platform.isIOS) ||
        !const bool.fromEnvironment('ISOLATED_LAB_PICKER_TEST'),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
