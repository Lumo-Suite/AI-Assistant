import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:workmanager/workmanager.dart';

import 'mail_progress.dart';
import 'ledger_background_stub.dart'
    if (dart.library.io) 'ledger_background.dart';
import 'commute_alerts.dart';

import 'mail_trips.dart';
import 'mail_reply.dart';
import 'inbox.dart';
import 'itinerary.dart';
import 'reservation_mail.dart';
import 'mail_web.dart' if (dart.library.io) 'mail_scan.dart';
import 'statement.dart';
import 'memory_store.dart';
import 'source_watch.dart';

const _task = 'com.lumosuite.aiAssistant.mailSync';
const _sourceTask = 'com.lumosuite.aiAssistant.sourceSync';
const _ledgerTask = 'com.lumosuite.aiAssistant.ledgerSync';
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
    try {
      if (name == _ledgerTask) return await syncScheduledLedger();
      if (name == _sourceTask) {
        final results = await (
          checkSources(background: true),
          _checkCommute(),
        ).wait;
        return results.$1;
      }
      if (name != _task) return true;
      return await syncMail(force: true, background: true);
    } catch (_) {
      return false;
    }
  });
}

final syncChanged = ValueNotifier<int>(0);
Future<void>? _ready;
Future<void> _initialize() =>
    _ready ??= Workmanager().initialize(mailDispatcher);

Future<void> scheduleLedger(bool enabled) async {
  if (!supportsMailSync) return;
  await _initialize();
  if (enabled) {
    await Workmanager().registerPeriodicTask(
      _ledgerTask,
      _ledgerTask,
      frequency: interval,
      constraints: Constraints(networkType: NetworkType.connected),
    );
  } else {
    await Workmanager().cancelByUniqueName(_ledgerTask);
  }
}

Future<void> scheduleSources({MemoryStore? store}) async {
  if (!supportsMailSync) return;
  await _initialize();
  final rows = await (store ?? DeviceMemoryStore.publicSources()).read();
  if (rows.any((r) => !r.archived) ||
      await SharedPreferencesAsync().getBool(CommuteAlerts.key) == true) {
    await Workmanager().registerPeriodicTask(
      _sourceTask,
      _sourceTask,
      frequency: const Duration(hours: 1),
      initialDelay: const Duration(hours: 1),
      constraints: Constraints(networkType: NetworkType.connected),
    );
  } else {
    await Workmanager().cancelByUniqueName(_sourceTask);
  }
}

Future<void> _checkCommute({bool renew = true}) async {
  try {
    if (renew) await CommuteAlerts.sync(morningStore());
    await CommuteAlerts.check();
  } catch (_) {
    // A locked device or unavailable traffic feed must not block other watches.
  }
}

void startSourceSync() {
  if (!supportsMailSync &&
      (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS)) {
    return;
  }
  var running = false;
  Future<void> check({bool renew = true}) async {
    if (running) return;
    running = true;
    try {
      await (checkSources(), _checkCommute(renew: renew)).wait;
    } catch (_) {
      // The next foreground refresh retries when protected storage is available.
    } finally {
      running = false;
      syncChanged.value++;
    }
  }

  AppLifecycleListener(onResume: check);
  Timer.periodic(const Duration(minutes: 5), (_) {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      check(renew: false);
    }
  });
  unawaited(check());
}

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
// Beta 13 and 14 stored the only inbox in row 1.
String _keyName(int id) =>
    id == 1 ? 'assistant.mail.key.v1' : 'assistant.mail.key.v1.$id';
typedef MailFetch = Future<void> Function(
  MailProgress,
  Future<void> Function(),
);
typedef MailAccount = ({int id, MailProgress? progress});
typedef MailReview = ({int id, String address, ImportPlan plan});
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
  _Snapshot(this.id, this.rev, this.key, this.progress, [this.syncStarted]);
  final int? syncStarted;
  final int id;
  String rev;
  final SecretKey key;
  final MailProgress progress;

  Future<List<int>> seal({bool syncing = false}) async {
    final box = await _cipher.encrypt(
      utf8.encode(
        jsonEncode({
          ...progress.toJson(),
          if (syncing) 'syncStarted': DateTime.now().millisecondsSinceEpoch,
        }),
      ),
      secretKey: key,
    );
    return box.concatenation();
  }

  // Never overwrite a review, disconnection or newer worker's checkpoint.
  Future<void> save({bool notify = true, bool syncing = false}) async {
    final next = const Uuid().v4();
    final count = await (await _open()).update(
      'inbox',
      {'rev': next, 'data': Uint8List.fromList(await seal(syncing: syncing))},
      where: 'id = ? AND rev = ?',
      whereArgs: [id, rev],
    );
    if (count != 1) throw _Stale();
    rev = next;
    if (notify) syncChanged.value++;
  }
}

Future<_Snapshot?> _load(int id) async {
  final row = (await (await _open()).query(
    'inbox',
    where: 'id = ?',
    whereArgs: [id],
  )).firstOrNull;
  if (row == null) return null;
  final key = SecretKey(base64Decode((await _secure.read(key: _keyName(id)))!));
  final box = SecretBox.fromConcatenation(
    row['data'] as Uint8List,
    nonceLength: 12,
    macLength: 16,
  );
  final decoded = await _cipher.decrypt(box, secretKey: key);
  final data = jsonDecode(utf8.decode(decoded)) as Map<String, dynamic>;
  return _Snapshot(
    id,
    row['rev'] as String,
    key,
    MailProgress.decode(data),
    data['syncStarted'],
  );
}

Future<List<int>> _ids() async {
  final rows = await (await _open()).query(
    'inbox',
    columns: ['id'],
    orderBy: 'rowid',
  );
  return rows.map((r) => r['id'] as int).toList();
}

Future<List<MailAccount>> mailAccounts() async {
  final accounts = <MailAccount>[];
  for (final id in await _ids()) {
    try {
      final snapshot = await _load(id);
      if (snapshot != null) accounts.add((id: id, progress: snapshot.progress));
    } catch (_) {
      accounts.add((id: id, progress: null));
    }
  }
  return accounts;
}

Future<void> setMailPaused(int id, bool paused) async {
  final snapshot = await _load(id);
  if (snapshot == null) throw _Stale();
  snapshot.progress.paused = paused;
  await snapshot.save();
}

Future<String> originalMail(
  int id,
  String key, {
  Future<String> Function(MailProgress, String, Future<void> Function()) read =
      fetchOriginal,
}) => _readOriginal(id, key, read);

Future<ReplyTarget> originalReplyTarget(int id, String key) async =>
    ReplyTarget.read(await _readOriginal(id, key, fetchMessage));

Future<List<OrderDraft>> originalOrders(
  int id,
  String key,
  String source,
) async {
  final message = await _readOriginal(id, key, fetchMessage);
  return reservationDrafts(message, source);
}

Future<T> _readOriginal<T>(
  int id,
  String key,
  Future<T> Function(MailProgress, String, Future<void> Function()) read,
) async {
  final snapshot = await _load(id);
  if (snapshot == null ||
      !snapshot.progress.inbox.enabled ||
      snapshot.progress.paused ||
      !snapshot.progress.inbox.messages.containsKey(key)) {
    throw const FormatException('邮件不可用');
  }
  final result = await read(
    snapshot.progress,
    key,
    () => snapshot.save(notify: false),
  );
  final latest = await _load(id);
  if (latest == null || latest.rev != snapshot.rev) {
    throw const FormatException('邮箱状态已更新，请重试');
  }
  return result;
}

Future<void> setInboxEnabled(int id, bool enabled) async {
  final snapshot = await _load(id);
  if (snapshot == null) throw _Stale();
  snapshot.progress.inbox.setEnabled(enabled);
  if (!enabled) snapshot.progress.trips = MailTrips();
  await snapshot.save();
}

Future<void> changeTripRule(
  int id,
  Future<void> Function(MailTrips) apply,
) async {
  final snapshot = await _load(id);
  if (snapshot == null ||
      !snapshot.progress.inbox.enabled ||
      snapshot.progress.paused) {
    throw const FormatException('请先开启邮箱同步和统一收件箱');
  }
  await apply(snapshot.progress.trips);
  await snapshot.save();
}

Future<void> setTripRule(int id, bool enabled) async {
  final snapshot = await _load(id);
  if (snapshot == null ||
      !snapshot.progress.inbox.enabled ||
      (enabled && snapshot.progress.paused)) {
    throw const FormatException('请先开启邮箱同步和统一收件箱');
  }
  snapshot.progress.trips = enabled
      ? (snapshot.progress.trips..enabled = true)
      : MailTrips();
  await snapshot.save();
}

Future<void> saveInboxMessage(
  int id,
  InboxMessage before,
  InboxMessage after,
) async {
  final snapshot = await _load(id);
  final inbox = snapshot?.progress.inbox;
  final current = inbox?.messages[before.key];
  if (snapshot == null ||
      inbox == null ||
      snapshot.progress.paused ||
      !inbox.enabled ||
      current == null ||
      after.key != before.key ||
      current.draft != before.draft ||
      current.replied != before.replied ||
      current.follow != before.follow ||
      current.star != before.star ||
      current.briefUntil != before.briefUntil) {
    throw _Stale();
  }
  inbox.messages[before.key] = current
      .review(
        draft: after.draft,
        replied: after.replied,
        follow: after.follow,
        star: after.star,
      )
      .setBriefUntil(after.replied ? null : after.briefUntil);
  await snapshot.save();
}

Future<void> renewMailAccess(
  String password, {
  required int id,
  bool googleOAuth = false,
  MailFetch fetch = fetchIncremental,
}) async {
  final old = await _load(id);
  if (old == null ||
      password.trim().isEmpty ||
      old.progress.googleOAuth && !googleOAuth) {
    throw _Stale();
  }
  final candidate = MailProgress.decode({
    ...jsonDecode(jsonEncode(old.progress)) as Map<String, dynamic>,
    'password': password,
    'googleOAuth': googleOAuth,
  });
  // Don't commit any checkpoints made with an unverified credential.
  await fetch(candidate, () async {});
  candidate.lastSuccess = DateTime.now().millisecondsSinceEpoch;
  candidate.failed = false;
  await _Snapshot(id, old.rev, old.key, candidate).save();
}

class DuplicateMailbox implements Exception {}

Future<int> connectMail(
  MailLogin login, {
  bool googleOAuth = false,
  MailFetch fetch = fetchIncremental,
}) async {
  await _initialize();
  final accounts = await mailAccounts();
  for (final account in accounts) {
    final other = account.progress?.login;
    if (other == null) throw _Stale();
    if (other.$1 == login.$1 &&
        other.$2.trim().toLowerCase() == login.$2.trim().toLowerCase()) {
      throw DuplicateMailbox();
    }
  }
  final p = MailProgress(login, googleOAuth: googleOAuth);
  await fetch(p, () async {});
  p.lastSuccess = DateTime.now().millisecondsSinceEpoch;
  final key = await _cipher.newSecretKey();
  final random = Random.secure();
  final id = 2 + random.nextInt(1 << 26) * (1 << 26) + random.nextInt(1 << 26);
  final snapshot = _Snapshot(id, const Uuid().v4(), key, p);
  await _secure.write(
    key: _keyName(id),
    value: base64Encode(await key.extractBytes()),
  );
  try {
    final bytes = Uint8List.fromList(await snapshot.seal());
    await (await _open()).transaction((tx) async {
      final current = await tx.query('inbox', columns: ['id']);
      final expected = accounts.map((a) => a.id).toSet();
      if (current.length != expected.length ||
          current.any((r) => !expected.contains(r['id']))) {
        throw _Stale();
      }
      await tx.insert('inbox', {'id': id, 'rev': snapshot.rev, 'data': bytes});
    });
    if (accounts.isEmpty) {
      await Workmanager().registerPeriodicTask(
        _task,
        _task,
        frequency: interval,
        initialDelay: interval,
        constraints: Constraints(networkType: NetworkType.connected),
      );
    }
  } catch (_) {
    await (await _open()).delete('inbox', where: 'id = ?', whereArgs: [id]);
    await _secure.delete(key: _keyName(id));
    rethrow;
  }
  syncChanged.value++;
  return id;
}

Future<void> disconnectMail(int id) async {
  await (await _open()).delete('inbox', where: 'id = ?', whereArgs: [id]);
  syncChanged.value++;
  try {
    await _secure.delete(key: _keyName(id));
  } finally {
    if ((await _ids()).isEmpty) {
      await _initialize();
      await Workmanager().cancelByUniqueName(_task);
    }
  }
}

Future<bool> syncMail({
  bool force = false,
  int? id,
  bool background = false,
  MailFetch? fetch,
  MemoryStore? tripStore,
  bool inboxOnly = false,
}) async {
  final clock = Stopwatch()..start();
  const budget = Duration(seconds: 16);
  final accounts = await mailAccounts();
  int attempted(MailAccount a) =>
      a.progress?.lastAttempt ?? a.progress?.lastSuccess ?? 0;
  accounts.sort((a, b) => attempted(a).compareTo(attempted(b)));
  var success = true;
  final pending = accounts.where((a) => id == null || a.id == id).iterator;
  Future<void> worker() async {
    while (pending.moveNext()) {
      final account = pending.current;
      if (background && clock.elapsed >= budget) return;
      try {
        final snapshot = await _load(account.id);
        if (snapshot == null || inboxOnly && !snapshot.progress.inbox.enabled) {
          continue;
        }
        if (background && clock.elapsed >= budget) return;
        final read =
            fetch ??
            (p, save) => fetchIncremental(
              p,
              save,
              budget: background ? budget - clock.elapsed : budget,
            );
        if (!await _syncOne(snapshot, force, read, tripStore)) success = false;
      } on _Stale {
        // Another worker or an in-app action won the write.
        continue;
      } catch (_) {
        success = false;
      }
    }
  }

  await Future.wait([worker(), worker()]);
  return success;
}

// Mailboxes can fetch concurrently, but each itinerary merge must see the
// previous merge's reservations before deciding whether to insert an order.
Future<void> _tripWrites = Future.value();

Future<bool> _syncOne(
  _Snapshot snapshot,
  bool force,
  MailFetch fetch,
  MemoryStore? tripStore,
) async {
  final p = snapshot.progress;
  final now = DateTime.now().millisecondsSinceEpoch;
  // The encrypted claim spans foreground and background isolates. A crashed
  // worker loses it after a minute, or immediately on a user edit.
  final started = snapshot.syncStarted;
  if (started != null && now >= started && now - started < 60000) return true;
  if (p.paused || p.count >= pendingLimit && !p.inbox.enabled) return true;
  final due =
      force ||
      started != null ||
      p.failed ||
      p.more ||
      now - (p.lastSuccess ?? 0) >= interval.inMilliseconds;
  if (!due && !p.trips.retry) return true;
  Future<void> checkpoint() => snapshot.save(notify: false, syncing: true);
  if (due) p.lastAttempt = now;
  await checkpoint();
  if (due) {
    try {
      await fetch(p, checkpoint);
      p.lastSuccess = DateTime.now().millisecondsSinceEpoch;
      p.failed = false;
    } on _Stale {
      rethrow;
    } catch (_) {
      p.failed = true;
      await snapshot.save();
      return false;
    }
  }
  if (p.inbox.enabled && p.trips.enabled && !p.paused) {
    final previous = _tripWrites;
    final done = Completer<void>();
    _tripWrites = done.future;
    try {
      await previous;
      p.trips.retry = true;
      await p.trips.apply(
        tripStore ?? DeviceMemoryStore(name: 'assistant.itinerary.v1'),
        checkpoint,
        DateTime.now(),
      );
      p.trips.retry = false;
    } on _Stale {
      rethrow;
    } catch (_) {
      await snapshot.save();
      return false;
    } finally {
      done.complete();
    }
  }
  await snapshot.save();
  return !p.failed;
}

Future<void> acknowledgeMail(int id, ImportPlan reviewed) async {
  for (int attempt = 0; attempt < 3; attempt++) {
    final snapshot = await _load(id);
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
