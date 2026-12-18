import 'dart:async';
import 'dart:io';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/personal_storage.dart';
import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

// Separate simulator entry point. The host stops this process inside SQLite's
// transaction, then launches the same binary to verify the committed version.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const token = String.fromEnvironment('STORAGE_FIXTURE');
  if (!Platform.isIOS || !RegExp(r'^[a-f0-9]{24}$').hasMatch(token)) return;
  const name = 'test.crash.$token';
  final marker = File('${Directory.systemTemp.path}/$name');
  final path = '${await getDatabasesPath()}/$name.db';
  final api = PersonalStorage(name: name, legacyPrefix: name);
  const base = '{"items":[],"budgets":{},"positions":[],"history":[]}';
  final next =
      '{"items":[],"budgets":{"2026-12":12345},"positions":[],"history":[]}';
  try {
    if (!await marker.exists()) {
      if (await api.getString(ledgerKey) != null) {
        throw StateError('unexpected fixture data');
      }
      await api.setString(ledgerKey, base);
      final writer = PersonalStorage(
        name: name,
        legacyPrefix: name,
        beforeCommit: () async {
          await marker.writeAsString('writing', flush: true);
          await Completer<void>().future;
        },
      );
      await writer.getString(ledgerKey);
      await writer.setString(ledgerKey, next);
      throw StateError('unexpected commit');
    }
    if (await marker.readAsString() != 'writing') return;
    final actual = await api.getString(ledgerKey);
    final db = await api.open();
    final result = await db.rawQuery('PRAGMA integrity_check');
    if (actual != base ||
        result.single.values.single != 'ok' ||
        (await api.versions(ledgerKey)).length != 1 ||
        (await db.query('chunks')).length != 1) {
      throw StateError('recovery failed');
    }
    await api.setString(ledgerKey, next);
    await db.close();
    final fresh = PersonalStorage(name: name, legacyPrefix: name);
    final restored = Book.decode((await fresh.getString(ledgerKey))!);
    if (restored.budgets['2026-12'] != 12345 ||
        (await fresh.versions(ledgerKey)).length != 2) {
      throw StateError('retry failed');
    }
    await (await fresh.open()).close();
    await deleteDatabase(path);
    await PersonalStorage.secure.delete(key: name);
    await marker.writeAsString('verified', flush: true);
  } catch (e) {
    await marker.writeAsString('error: ${e.runtimeType} $e', flush: true);
  }
}
