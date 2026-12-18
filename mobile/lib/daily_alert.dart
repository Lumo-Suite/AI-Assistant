import 'package:flutter/foundation.dart';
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
    if (ios == null) return false;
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

  static Future<void> setFlightAlerts(bool enabled) async {
    await start();
    final prefs = SharedPreferencesAsync();
    if (!enabled) {
      await prefs.remove(flightKey);
      await plugin.cancel(id: flightId);
      return;
    }
    if (!await allowed(request: true)) {
      throw const FormatException('通知未获授权，请在系统设置中允许通知');
    }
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
      ),
    );
  }

  static Future<void> set(int? minutes) async {
    await start();
    final prefs = SharedPreferencesAsync();
    if (minutes == null) {
      await plugin.cancel(id: id);
      await prefs.remove(key);
      return;
    }
    if (!await allowed(request: true)) {
      throw const FormatException('通知未获授权，请在系统设置中允许通知');
    }
    zones.initializeTimeZones();
    final location = tz.getLocation(
      (await FlutterTimezone.getLocalTimezone()).identifier,
    );
    await plugin.zonedSchedule(
      id: id,
      title: 'AI Assistant',
      body: '每日简报已就绪，打开消息中心查看',
      scheduledDate: nextBrief(tz.TZDateTime.now(location), minutes),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('daily_brief', '每日简报'),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
    await prefs.setInt(key, minutes);
  }
}
