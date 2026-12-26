import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime nextBrief(tz.TZDateTime now, int minutes) {
  tz.TZDateTime at(int offset) => tz.TZDateTime(
    now.location,
    now.year,
    now.month,
    now.day + offset,
    minutes ~/ 60,
    minutes % 60,
  );
  return at(0).isAfter(now) ? at(0) : at(1);
}

class DailyAlert {
  static const id = 17001, key = 'daily.brief.minutes';
  static const permissionDeniedKey = 'brief.notifications.denied.v1';
  static const flightId = 17002, flightKey = 'brief.flight.alerts.v1';
  static const trafficId = 17003, commuteStart = 17010, commuteLimit = 7;
  static bool isCommute(int? value) =>
      value != null &&
      value >= commuteStart &&
      value < commuteStart + commuteLimit;
  static const careStart = 17100, careLimit = 48;
  static bool isCare(int? value) =>
      value != null && value >= careStart && value < careStart + careLimit;
  static bool opensBrief(int? value) =>
      value == id ||
      value == flightId ||
      value == trafficId ||
      isCommute(value) ||
      isCare(value);
  static final plugin = FlutterLocalNotificationsPlugin();
  static final open = ValueNotifier(false);
  static bool get supported =>
      !kIsWeb &&
      [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.windows,
      ].contains(defaultTargetPlatform);
  static Future<void>? _ready;

  static Future<void> start() async {
    if (!supported) return;
    try {
      await (_ready ??= _init());
    } catch (_) {
      _ready = null;
      rethrow;
    }
  }

  static Future<void> _init() async {
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
        windows: WindowsInitializationSettings(
          appName: 'AI Assistant',
          appUserModelId: 'LumoSuite.AIAssistant',
          guid: 'd0f7e74c-4c10-4df9-8ff6-5a2b36e9db61',
        ),
      ),
      onDidReceiveNotificationResponse: (event) {
        if (opensBrief(event.id)) open.value = true;
      },
    );
    final launch = await plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true &&
        opensBrief(launch?.notificationResponse?.id)) {
      open.value = true;
    }
  }

  static Future<bool> allowed({bool request = false}) async {
    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      return (request
              ? await android.requestNotificationsPermission()
              : await android.areNotificationsEnabled()) ??
          false;
    }
    final ios = plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios == null) {
      // Windows notifications do not require a runtime permission prompt.
      return defaultTargetPlatform == TargetPlatform.windows;
    }
    if (request) {
      return await ios.requestPermissions(
            alert: true,
            sound: true,
            badge: false,
          ) ??
          false;
    }
    return (await ios.checkPermissions())?.isEnabled ?? false;
  }

  static Future<bool> openSettings() async {
    try {
      return await const MethodChannel('assistant/notifications')
              .invokeMethod<bool>('openSettings') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> _requirePermission(SharedPreferencesAsync prefs) async {
    if (!await allowed(request: true)) {
      await prefs.setBool(permissionDeniedKey, true);
      throw const FormatException('通知未获授权，请在系统设置中允许通知');
    }
    await prefs.remove(permissionDeniedKey);
  }

  static Future<void> setFlightAlerts(bool enabled) async {
    await start();
    final prefs = SharedPreferencesAsync();
    if (!enabled) {
      await prefs.remove(flightKey);
      await plugin.cancel(id: flightId);
      return;
    }
    await _requirePermission(prefs);
    await prefs.setBool(flightKey, true);
  }

  static Future<void> flightChanged() async {
    if (!supported ||
        await SharedPreferencesAsync().getBool(flightKey) != true) {
      return;
    }
    await start();
    if (!await allowed()) return;
    await plugin.show(
      id: flightId,
      title: 'AI Assistant',
      body: '行程有新动态，请打开消息中心查看',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'flight_changes',
          '航班动态',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
        windows: WindowsNotificationDetails(),
      ),
    );
  }

  static Future<void> _tail = Future.value();
  static Future<void> _queue(Future<void> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.catchError((Object _) {});
    return result;
  }

  static Future<void> restore() => _queue(() async {
    if (!supported) return;
    await start();
    final prefs = SharedPreferencesAsync();
    if (await prefs.getBool(_clearing) == true) {
      await prefs.remove(key);
      await _cancel(prefs);
      return;
    }
    final minutes = await prefs.getInt(key);
    if (minutes == null || !await allowed()) {
      if (await _pending() != null) await _cancel(prefs);
      return;
    }
    await _schedule(minutes);
  });

  static const _clearing = 'daily.brief.clearing';

  static Future<PendingNotificationRequest?> _pending() async =>
      (await plugin.pendingNotificationRequests())
          .where((r) => r.id == id)
          .firstOrNull;

  static Future<void> _cancel(SharedPreferencesAsync prefs) async {
    await plugin.cancel(id: id);
    if (await _pending() != null) {
      throw const FormatException('每日简报尚未取消，请重试');
    }
    await prefs.remove(_clearing);
  }

  static Future<void> set(int? minutes) => _queue(() async {
    await start();
    final prefs = SharedPreferencesAsync();
    if (minutes == null) {
      await prefs.setBool(_clearing, true);
      await prefs.remove(key);
      await _cancel(prefs);
      return;
    }
    RangeError.checkValueInInterval(minutes, 0, 1439);
    await _requirePermission(prefs);
    final previous = await prefs.getInt(key);
    try {
      await _schedule(minutes);
      await prefs.remove(_clearing);
      await prefs.setInt(key, minutes);
    } catch (_) {
      if (previous == null) {
        await _cancel(prefs);
      } else {
        await _schedule(previous);
      }
      rethrow;
    }
  });

  static Future<void> _schedule(int minutes) async {
    RangeError.checkValueInInterval(minutes, 0, 1439);
    zones.initializeTimeZones();
    final location = tz.getLocation(
      (await FlutterTimezone.getLocalTimezone()).identifier,
    );
    final token = 'brief:$minutes:${location.name}';
    if ((await _pending())?.payload == token) return;
    await plugin.zonedSchedule(
      id: id,
      payload: token,
      title: 'AI Assistant',
      body: '每日简报已就绪，打开消息中心查看',
      scheduledDate: nextBrief(tz.TZDateTime.now(location), minutes),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('daily_brief', '每日简报'),
        iOS: DarwinNotificationDetails(),
        windows: WindowsNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
    if ((await _pending())?.payload != token) {
      throw const FormatException('每日简报未加入系统通知队列，请重试');
    }
  }
}
