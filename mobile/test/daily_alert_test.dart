import 'package:ai_assistant/daily_alert.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('notification settings handles unavailable OS handlers', (
    t,
  ) async {
    const channel = MethodChannel('assistant/notifications');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw MissingPluginException();
    });
    expect(await DailyAlert.openSettings(), isFalse);
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'unavailable');
    });
    expect(await DailyAlert.openSettings(), isFalse);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openSettings');
      expect(call.arguments, isNull);
      return true;
    });
    expect(await DailyAlert.openSettings(), isTrue);
  });

  testWidgets(
    'daily schedule repairs only missing or changed slots without asking again',
    (t) async {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final prefs = SharedPreferencesAsync();
      final messenger = t.binding.defaultBinaryMessenger;
      var zone = 'Asia/Shanghai';
      messenger.setMockMethodCallHandler(
        const MethodChannel('flutter_timezone'),
        (_) async => zone,
      );
      final slots = <int, Map>{
        DailyAlert.careStart: {},
        DailyAlert.flightId: {},
      };
      var prompts = 0, scheduled = 0;
      bool allowed = false, stuck = false, drop = false;
      messenger.setMockMethodCallHandler(
        const MethodChannel('dexterous.com/flutter/local_notifications'),
        (call) async {
          switch (call.method) {
            case 'initialize':
              return true;
            case 'getNotificationAppLaunchDetails':
              return null;
            case 'requestNotificationsPermission':
              prompts++;
              return allowed;
            case 'areNotificationsEnabled':
              return allowed;
            case 'pendingNotificationRequests':
              return [
                for (final item in slots.entries)
                  {'id': item.key, 'payload': item.value['payload']},
              ];
            case 'cancel':
              if (!stuck) slots.remove(call.arguments['id']);
              return null;
            case 'zonedSchedule':
              scheduled++;
              if (!drop) slots[call.arguments['id']] = call.arguments;
              return null;
            default:
              throw StateError(call.method);
          }
        },
      );
      await DailyAlert.restore();
      expect(prompts, 0);
      await expectLater(DailyAlert.set(480), throwsFormatException);
      expect(await prefs.getInt(DailyAlert.key), isNull);
      expect(await prefs.getBool(DailyAlert.permissionDeniedKey), isTrue);
      allowed = true;
      drop = true;
      await expectLater(DailyAlert.set(480), throwsFormatException);
      expect(await prefs.getInt(DailyAlert.key), isNull);
      drop = false;
      await DailyAlert.set(480);
      expect(await prefs.getBool(DailyAlert.permissionDeniedKey), isNull);
      final before = scheduled;
      await DailyAlert.restore();
      expect(scheduled, before);
      slots.remove(DailyAlert.id);
      await Future.wait([DailyAlert.restore(), DailyAlert.restore()]);
      expect(scheduled, before + 1);
      zone = 'America/New_York';
      await DailyAlert.restore();
      expect(scheduled, before + 2);
      expect(slots[DailyAlert.id]!['scheduledDateTime'], contains('T08:00'));
      expect(slots[DailyAlert.id]!['timeZoneName'], zone);
      expect(slots[DailyAlert.id]!['body'], '每日简报已就绪，打开消息中心查看');
      allowed = false;
      await DailyAlert.restore();
      expect(slots.containsKey(DailyAlert.id), isFalse);
      expect(await prefs.getInt(DailyAlert.key), 480);
      allowed = true;
      await DailyAlert.restore();
      expect(prompts, 3);
      expect(slots.containsKey(DailyAlert.id), isTrue);
      drop = true;
      await expectLater(DailyAlert.set(630), throwsFormatException);
      expect(await prefs.getInt(DailyAlert.key), 480);
      stuck = true;
      await expectLater(DailyAlert.set(null), throwsFormatException);
      expect(await prefs.getInt(DailyAlert.key), isNull);
      stuck = false;
      await DailyAlert.restore();
      expect(
        slots.keys,
        unorderedEquals([DailyAlert.careStart, DailyAlert.flightId]),
      );
      expect(prompts, 4);
    },
  );
}
