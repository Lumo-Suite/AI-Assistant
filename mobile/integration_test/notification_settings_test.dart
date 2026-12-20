import 'dart:io';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:ai_assistant/daily_alert.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'isolated denial opens settings without silently enabling a daily alert',
    (tester) async {
      final prefs = SharedPreferencesAsync();
      await DailyAlert.start();
      expect(await DailyAlert.allowed(), isFalse);
      expect(await prefs.getInt(DailyAlert.key), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Brief(
            agenda: Agenda(prefs),
            save: (_) async => true,
            edit: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final settings = find.text('打开系统通知设置');
      expect(settings, findsNothing);
      Future<void> selectTime() async {
        await tester.tap(find.text('每日简报'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }

      Future<void> waitUntil(bool Function() check) async {
        final deadline = DateTime.now().add(const Duration(seconds: 65));
        while (!check() && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(check(), isTrue);
      }

      await selectTime();
      await waitUntil(() => settings.evaluate().isNotEmpty);
      expect(await prefs.getInt(DailyAlert.key), isNull);
      expect(await DailyAlert.allowed(), isFalse);
      var returned = false;
      final lifecycle = AppLifecycleListener(onResume: () => returned = true);
      addTearDown(lifecycle.dispose);
      await tester.tap(settings);
      if (const bool.fromEnvironment('RETURN_WITHOUT_GRANT')) {
        await waitUntil(() => returned);
        await tester.pumpAndSettle();
        expect(settings, findsOneWidget);
        expect(await DailyAlert.allowed(), isFalse);
        expect(await prefs.getInt(DailyAlert.key), isNull);
        expect(await DailyAlert.plugin.pendingNotificationRequests(), isEmpty);
        await tester.pumpWidget(const SizedBox());
        return;
      }
      await waitUntil(() => settings.evaluate().isEmpty);
      expect(returned, isTrue);
      expect(await DailyAlert.allowed(), isTrue);
      expect(await prefs.getInt(DailyAlert.key), isNull);
      final plugin = DailyAlert.plugin;
      expect(
        (await plugin.pendingNotificationRequests()).where(
          (r) => r.id == DailyAlert.id,
        ),
        isEmpty,
      );
      try {
        await selectTime();
        await waitUntil(
          () => tester.widget<Switch>(find.byType(Switch).first).value,
        );
        expect(await prefs.getInt(DailyAlert.key), 480);
        expect(
          (await plugin.pendingNotificationRequests()).where(
            (r) => r.id == DailyAlert.id,
          ),
          hasLength(1),
        );
      } finally {
        await DailyAlert.set(null);
        await tester.pumpWidget(const SizedBox());
      }
    },
    skip:
        !(Platform.isIOS &&
                const bool.fromEnvironment('ISOLATED_IOS_ALERT_TEST') ||
            Platform.isAndroid &&
                const bool.fromEnvironment('ISOLATED_ANDROID_ALERT_TEST')),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
