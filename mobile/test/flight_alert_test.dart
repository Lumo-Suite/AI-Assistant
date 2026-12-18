import 'package:ai_assistant/daily_alert.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets(
    'alert defaults off, permission, private generic message, revocation and cancel',
    (t) async {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final shown = <Map>[], removed = <int>[];
      bool allowed = false;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        switch (call.method) {
          case 'initialize':
            return true;
          case 'getNotificationAppLaunchDetails':
            return null;
          case 'requestNotificationsPermission':
          case 'areNotificationsEnabled':
            return allowed;
          case 'show':
            shown.add(call.arguments);
            return null;
          case 'cancel':
            removed.add(call.arguments['id']);
            return null;
          default:
            throw StateError(call.method);
        }
      });
      final prefs = SharedPreferencesAsync();
      await DailyAlert.flightChanged();
      expect(shown, isEmpty);
      await expectLater(
        DailyAlert.setFlightAlerts(true),
        throwsFormatException,
      );
      expect(await prefs.getBool(DailyAlert.flightKey), isNull);
      allowed = true;
      await DailyAlert.setFlightAlerts(true);
      await DailyAlert.flightChanged();
      expect(shown.single['id'], DailyAlert.flightId);
      expect(shown.single['body'], '行程有新动态，请打开消息中心查看');
      expect(shown.single['payload'], '');
      allowed = false;
      await DailyAlert.flightChanged();
      expect(shown.length, 1);
      await DailyAlert.setFlightAlerts(false);
      expect(removed, [DailyAlert.flightId]);
      allowed = true;
      await DailyAlert.flightChanged();
      expect(shown.length, 1);
    },
  );
}
