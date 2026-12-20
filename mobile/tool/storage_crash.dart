import 'dart:async';
import 'dart:convert';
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
  if (!(Platform.isIOS || Platform.isAndroid) ||
      !RegExp(r'^[a-f0-9]{24}$').hasMatch(token)) {
    return;
  }
  const name = 'test.crash.$token';
  final marker = File('${Directory.systemTemp.path}/$name');
  final path = '${await getDatabasesPath()}/$name.db';
  final api = PersonalStorage(name: name, legacyPrefix: name);
  const base = '{"items":[],"budgets":{},"positions":[],"history":[]}';
  final next = jsonEncode(
    Book(
      [Bill(DateTime(2026, 12, 18), '购物', -1234, 'fixture', id: 'crash')],
      {'2026-12': 12345},
      [
        Position(
          FinanceKind.debt,
          'fixture',
          7654,
          DateTime(2026, 12, 18),
          id: 'loan',
        ),
      ],
    ),
  );
  Future<void> stop(String stage) async {
    await marker.writeAsString(stage, flush: true);
    await Completer<void>().future;
  }

  PersonalStorage interrupted(String stage) => PersonalStorage(
    name: name,
    legacyPrefix: name,
    beforeCommit: () => stop(stage),
  );
  Future<void> verifyRestored() async {
    final db = await api.open();
    final history = await api.versions(ledgerKey);
    final audit = (await api.restoreHistory(ledgerKey)).single;
    if ((await db.rawQuery('PRAGMA integrity_check')).single.values.single !=
            'ok' ||
        (await db.query('chunks')).length != 4 ||
        await api.getString(ledgerKey) != base ||
        history.length != 3 ||
        audit.previous != history[1].id ||
        audit.source != history.last.id ||
        audit.result != history.first.id ||
        audit.stamp != history.first.stamp ||
        history.first.action != 'restore:${history.last.id}') {
      throw StateError('restore audit mismatch');
    }
    final previous = await api.preview(ledgerKey, audit.previous);
    if (previous.target.records != 1 ||
        previous.target.balance != -7654 ||
        previous.target.positions != 1 ||
        previous.current.records != 0 ||
        previous.current.balance != 0) {
      throw StateError('previous version mismatch');
    }
    await db.close();
    await deleteDatabase(path);
    await PersonalStorage.secure.delete(key: name);
    await PersonalStorage.secure.delete(key: '$name.key.1');
    await marker.writeAsString('verified', flush: true);
  }

  try {
    final stage = await marker.exists() ? await marker.readAsString() : null;
    if (Platform.isAndroid && stage == null) {
      await stop('installed');
    }
    if (stage == null || stage == 'installed') {
      if (await api.getString(ledgerKey) != null) {
        throw StateError('unexpected fixture data');
      }
      await api.setString(ledgerKey, base);
      final writer = interrupted('writing');
      await writer.getString(ledgerKey);
      await writer.setString(ledgerKey, next);
      throw StateError('unexpected commit');
    }
    if (stage == 'committed') {
      await verifyRestored();
      return;
    }
    if (![
      'writing',
      'rotating',
      'retiring',
      'removed',
      'restoring',
    ].contains(stage)) {
      return;
    }
    final actual = await api.getString(ledgerKey);
    final db = await api.open();
    final result = await db.rawQuery('PRAGMA integrity_check');
    final count = stage == 'writing' ? 1 : 2;
    if (actual != (stage == 'writing' ? base : next) ||
        result.single.values.single != 'ok' ||
        (await api.restoreHistory(ledgerKey)).isNotEmpty ||
        (await api.versions(ledgerKey)).length != count ||
        (await db.query('chunks')).length != count) {
      throw StateError('recovery failed');
    }
    if (stage == 'writing') {
      await api.setString(ledgerKey, next);
      await interrupted('rotating').rotateKey();
      throw StateError('unexpected key rotation');
    }
    if (stage == 'rotating') {
      if (await api.lastRotation() != null ||
          await PersonalStorage.secure.read(key: '$name.key.1') == null) {
        throw StateError('key rotation recovery failed');
      }
      await PersonalStorage(
        name: name,
        legacyPrefix: name,
        beforeKeyRemoval: () => stop('retiring'),
      ).rotateKey();
      throw StateError('unexpected cleanup');
    }
    if (stage == 'retiring' || stage == 'removed') {
      final pending = await db.query('key_retirements');
      if (await api.lastRotation() == null) {
        throw StateError('rotation missing');
      }
      if (pending.single['generation'] != 0) {
        throw StateError('wrong retirement');
      }
      if (await PersonalStorage.secure.containsKey(key: name) !=
          (stage == 'retiring')) {
        throw StateError('retired key mismatch at $stage');
      }
      if (stage == 'retiring') {
        await PersonalStorage(
          name: name,
          legacyPrefix: name,
          afterKeyRemoval: () => stop('removed'),
        ).retryKeyCleanup();
        throw StateError('unexpected cleanup commit');
      }
      if (!await api.retryKeyCleanup() ||
          (await db.query('key_retirements')).isNotEmpty ||
          await api.getString(ledgerKey) != next) {
        throw StateError('cleanup retry failed');
      }
      final writer = interrupted('restoring');
      await writer.getString(ledgerKey);
      final source = (await writer.versions(ledgerKey)).last;
      final plan = await writer.preview(ledgerKey, source.id);
      if (plan.current.records != 1 || plan.target.records != 0) {
        throw StateError('invalid preview');
      }
      await writer.restore(plan);
      throw StateError('unexpected restore');
    }
    if (await api.lastRotation() == null ||
        await PersonalStorage.secure.read(key: name) != null) {
      throw StateError('wrong active key');
    }
    await db.close();
    final fresh = PersonalStorage(name: name, legacyPrefix: name);
    final restored = Book.decode((await fresh.getString(ledgerKey))!);
    if (restored.budgets['2026-12'] != 12345 ||
        restored.items.single.netCents != -1234 ||
        restored.liabilities != 7654 ||
        (await fresh.versions(ledgerKey)).length != 2) {
      throw StateError('retry failed');
    }
    final source = (await fresh.versions(ledgerKey)).last;
    await fresh.restore(await fresh.preview(ledgerKey, source.id));
    if (Platform.isAndroid) await stop('committed');
    await (await fresh.open()).close();
    await verifyRestored();
  } catch (e) {
    await marker.writeAsString('error: ${e.runtimeType} $e', flush: true);
  }
}
