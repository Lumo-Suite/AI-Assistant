import 'dart:io';

import 'package:ai_assistant/daily_alert.dart';
import 'package:ai_assistant/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isIOS ||
      !const bool.fromEnvironment('ISOLATED_IOS_ALERT_TEST') ||
      await SharedPreferencesAsync().getInt(DailyAlert.key) != null) {
    app.main();
    return;
  }
  runApp(const MaterialApp(home: Scaffold(body: Text('Scheduling'))));
  await DailyAlert.start();
  if (!await DailyAlert.allowed(request: true)) throw StateError('Denied');
  final at = DateTime.now().add(const Duration(seconds: 135));
  await DailyAlert.set(at.hour * 60 + at.minute);
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('Brief scheduled'))),
    ),
  );
}
