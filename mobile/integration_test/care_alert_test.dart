import 'dart:io';

import 'package:ai_assistant/care.dart';
import 'package:ai_assistant/care_alerts.dart';
import 'package:ai_assistant/daily_alert.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'pause, resume, deliver and complete an isolated visit',
    (tester) async {
      final store = DeviceMemoryStore(name: 'qa.care.notification');
      final plugin = DailyAlert.plugin;
      Future<Care> read() async => Care.decode((await store.read()).single);
      Future<void> change(Care next) async {
        await store.write(next.original, next.record());
        await CareAlerts.sync(store);
      }

      Future<void> verifyPending(int count) async {
        final rows = await plugin.pendingNotificationRequests();
        expect(rows.where((r) => DailyAlert.isCare(r.id)), hasLength(count));
        expect(rows.where((r) => r.id == DailyAlert.id), hasLength(1));
      }

      await DailyAlert.start();
      expect(await store.read(), isEmpty);
      expect(await DailyAlert.allowed(request: true), isTrue);
      try {
        final next = DateTime.now().add(const Duration(seconds: 80));
        final at = DateTime(
          next.year,
          next.month,
          next.day,
          next.hour,
          next.minute,
        );
        await DailyAlert.set((at.hour + 1) % 24 * 60 + at.minute);
        final visit = Care(
          CareKind.visit,
          'private visit',
          'private owner',
          at,
        );
        await store.write(null, visit.record());
        expect((await CareAlerts.sync(store, enable: true)).scheduled, 1);
        await verifyPending(1);
        await change((await read()).change(paused: true));
        await verifyPending(0);
        await change((await read()).change(paused: false));
        await verifyPending(1);
        stdout.writeln('visit scheduled for $at');
        final timeout = at.add(const Duration(seconds: 90));
        while (DateTime.now().isBefore(timeout)) {
          final active = await plugin.getActiveNotifications();
          final alerts = active.where((a) => DailyAlert.isCare(a.id));
          if (alerts.isNotEmpty) {
            expect(DateTime.now().isBefore(at), isFalse);
            expect(alerts.single.title, 'AI Assistant');
            expect(alerts.single.body, '有计划到期，请打开消息中心查看');
            stdout.writeln('visit delivered at ${DateTime.now()}');
            break;
          }
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        expect(
          (await plugin.getActiveNotifications()).where(
            (a) => DailyAlert.isCare(a.id),
          ),
          hasLength(1),
        );
        final done = DateTime.now();
        await change((await read()).complete(done));
        expect((await read()).times.single, done);
        await verifyPending(0);
        expect(
          (await plugin.getActiveNotifications()).where(
            (a) => DailyAlert.isCare(a.id),
          ),
          isEmpty,
        );
      } finally {
        await CareAlerts.sync(store, enable: false);
        await DailyAlert.set(null);
        for (final record in await store.read()) {
          await store.write(record, null);
        }
      }
    },
    skip:
        !(Platform.isAndroid || Platform.isIOS) ||
        !const bool.fromEnvironment('ISOLATED_CARE_ALERT_TEST'),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
