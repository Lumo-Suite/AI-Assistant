import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void initializeWindowsDatabase() {
  if (defaultTargetPlatform != TargetPlatform.windows) return;
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
}
