import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:workmanager/workmanager.dart';

import 'mail_progress.dart';
import 'mail_web.dart' if (dart.library.io) 'mail_scan.dart';
import 'statement.dart';

const _task = 'com.lumosuite.aiAssistant.mailSync';
const interval = Duration(minutes: 30);
bool get supportsMailSync =>
    !kIsWeb &&
    [
      TargetPlatform.android,
      TargetPlatform.iOS,
    ].contains(defaultTargetPlatform);

@pragma('vm:entry-point')
void mailDispatcher() {
  Workmanager().executeTask((name, input) async {
    if (name != _task) return true;
    try {
      return await syncMail(force: true);
    } catch (_) {
      return false;
    }
  });
}

final syncChanged = ValueNotifier<int>(0);
Future<void>? _ready;
Future<void> _initialize() =>
    _ready ??= Workmanager().initialize(mailDispatcher);

void startMailSync() {
  if (!supportsMailSync) return;
  Future<void> check() async {
    try {
      await _initialize();
      await syncMail();
    } catch (_) {
      // A locked device can temporarily deny access to the key.
    } finally {
      syncChanged.value++;
    }
  }

  AppLifecycleListener(onResume: check);
  Timer.periodic(interval, (_) => check());
  unawaited(check());
}

const _secure = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
);
const _keyName = 'assistant.mail.key.v1';
final _cipher = AesGcm.with256bits();
Future<Database> _open() async => openDatabase(
  '${await getDatabasesPath()}/mail_sync.db',
  version: 1,
  onCreate: (db, _) => db.execute(
    'CREATE TABLE inbox (id INTEGER PRIMARY KEY, rev TEXT, data BLOB)',
  ),
);

class _Stale implements Exception {}

class _Snapshot {
  _Snapshot(this.rev, this.key, this.progress);
  String rev;
  final SecretKey key;
  final MailProgress progress;

  Future<List<int>> seal() async {
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(progress)),
      secretKey: key,
    );
    return box.concatenation();
  }

  // Never overwrite a review, disconnection or newer worker's checkpoint.
  Future<void> save() async {
    final next = const Uuid().v4();
    final count = await (await _open()).update(
      'inbox',
      {'rev': next, 'data': Uint8List.fromList(await seal())},
      where: 'id = 1 AND rev = ?',
      whereArgs: [rev],
    );
    if (count != 1) throw _Stale();
    rev = next;
    syncChanged.value++;
  }
}

Future<_Snapshot?> _load() async {
  final row = (await (await _open()).query('inbox')).firstOrNull;
  if (row == null) return null;
  final key = SecretKey(base64Decode((await _secure.read(key: _keyName))!));
  final box = SecretBox.fromConcatenation(
    row['data'] as Uint8List,
    nonceLength: 12,
    macLength: 16,
  );
  final decoded = await _cipher.decrypt(box, secretKey: key);
  return _Snapshot(
    row['rev'] as String,
    key,
    MailProgress.decode(jsonDecode(utf8.decode(decoded))),
  );
}

Future<MailProgress?> mailStatus() async => (await _load())?.progress;

Future<void> connectMail(
  MailLogin login, {
  Future<void> Function(MailProgress, Future<void> Function()) fetch =
      fetchIncremental,
}) async {
  await _initialize();
  if (await _load() != null) throw _Stale();
  final p = MailProgress(login);
  await fetch(p, () async {});
  p.lastSuccess = DateTime.now().millisecondsSinceEpoch;
  final key = await _cipher.newSecretKey();
  final snapshot = _Snapshot(const Uuid().v4(), key, p);
  await _secure.write(
    key: _keyName,
    value: base64Encode(await key.extractBytes()),
  );
  try {
    await (await _open()).insert('inbox', {
      'id': 1,
      'rev': snapshot.rev,
      'data': Uint8List.fromList(await snapshot.seal()),
    });
    await Workmanager().registerPeriodicTask(
      _task,
      _task,
      frequency: interval,
      initialDelay: interval,
      constraints: Constraints(networkType: NetworkType.connected),
    );
  } catch (_) {
    await disconnectMail();
    rethrow;
  }
  syncChanged.value++;
}

Future<void> disconnectMail() async {
  await (await _open()).delete('inbox');
  syncChanged.value++;
  try {
    await _secure.delete(key: _keyName);
  } finally {
    await _initialize();
    await Workmanager().cancelByUniqueName(_task);
  }
}

Future<bool> syncMail({bool force = false}) async {
  final snapshot = await _load();
  if (snapshot == null) return true;
  final p = snapshot.progress;
  final now = DateTime.now().millisecondsSinceEpoch;
  if (p.count >= 500 ||
      !force &&
          !p.more &&
          now - (p.lastSuccess ?? 0) < interval.inMilliseconds) {
    return true;
  }
  try {
    try {
      await fetchIncremental(p, snapshot.save);
      p.lastSuccess = DateTime.now().millisecondsSinceEpoch;
      p.failed = false;
    } on _Stale {
      rethrow;
    } catch (_) {
      p.failed = true;
    }
    await snapshot.save();
    return !p.failed;
  } on _Stale {
    return true;
  }
}

Future<void> acknowledgeMail(ImportPlan reviewed) async {
  for (int attempt = 0; attempt < 3; attempt++) {
    final snapshot = await _load();
    if (snapshot == null) return;
    snapshot.progress.acknowledge(reviewed);
    try {
      await snapshot.save();
      return;
    } on _Stale {
      continue;
    }
  }
  throw _Stale();
}
