import 'dart:io';

import 'package:ai_assistant/daily_alert.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'isolated device restores and delivers a generic daily alert',
    (tester) async {
      await DailyAlert.start();
      expect(await DailyAlert.allowed(), isFalse);
      if (Platform.isIOS) {
        expect(await DailyAlert.allowed(request: true), isTrue);
      }
      for (var i = 0; i < 50 && !await DailyAlert.allowed(); i++) {
        if (i == 0) stdout.writeln('notification fixture awaiting grant');
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      expect(await DailyAlert.allowed(), isTrue);
      final plugin = DailyAlert.plugin;
      try {
        final next = DateTime.now().add(const Duration(seconds: 75));
        await DailyAlert.set(next.hour * 60 + next.minute);
        await plugin.cancel(id: DailyAlert.id);
        expect(
          (await plugin.pendingNotificationRequests()).where(
            (r) => r.id == DailyAlert.id,
          ),
          isEmpty,
        );
        await DailyAlert.restore();
        await DailyAlert.restore();
        final request = (await plugin.pendingNotificationRequests())
            .singleWhere((r) => r.id == DailyAlert.id);
        expect(request.body, '每日简报已就绪，打开消息中心查看');
        stdout.writeln('notification fixture scheduled');
        for (var i = 0; i < 120; i++) {
          final delivered = (await plugin.getActiveNotifications()).where(
            (r) => r.id == DailyAlert.id,
          );
          if (delivered.isNotEmpty) {
            expect(delivered.single.title, 'AI Assistant');
            expect(delivered.single.body, request.body);
            stdout.writeln('notification fixture delivered');
            break;
          }
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        expect(
          (await plugin.getActiveNotifications()).any(
            (r) => r.id == DailyAlert.id,
          ),
          isTrue,
        );
      } finally {
        await DailyAlert.set(null);
      }
      expect(
        (await plugin.pendingNotificationRequests()).any(
          (r) => r.id == DailyAlert.id,
        ),
        isFalse,
      );
      expect(
        (await plugin.getActiveNotifications()).any(
          (r) => r.id == DailyAlert.id,
        ),
        isFalse,
      );
    },
    skip:
        !(Platform.isAndroid &&
                const bool.fromEnvironment('ISOLATED_ANDROID_ALERT_TEST') ||
            Platform.isIOS &&
                const bool.fromEnvironment('ISOLATED_IOS_ALERT_TEST')),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
