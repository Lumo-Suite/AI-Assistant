import 'dart:async';
import 'dart:convert';

import 'ledger_data.dart';
import 'ledger_lan.dart';
import 'personal_storage.dart';
import 'vault.dart';

Future<bool> syncScheduledLedger({PersonalStorage? storage}) async {
  final store = storage ?? PersonalStorage();
  final plan = await store.ledgerSchedule();
  if (plan == null) return true;
  var status = '连接未完成，稍后重试';
  var complete = false;
  try {
    final target = lanTarget(plan.endpoint);
    final peer = (await store.peers()).singleWhere(
      (p) => p.remote == plan.remote,
    );
    final raw = await store.getString(ledgerKey);
    if (raw != null && raw.startsWith(Vault.prefix)) {
      status = '密码账本已暂停后台同步';
      complete = true;
    } else {
      final session = LedgerExchange(
        await store.identity(),
        peer,
        raw == null ? Book([], {}) : Book.decode(raw),
        autoMerge: true,
        verify: (p) =>
            store.verifyPeer(p, checkLedger: true, scheduleId: plan.id),
        persist: (p, b) => store.exchange(
          p,
          ledger: b == null ? null : jsonEncode(b),
          scheduleId: plan.id,
        ),
      );
      final timer = Timer(const Duration(seconds: 18), session.close);
      try {
        status = switch (await session.start(connect: target)) {
          ExchangeResult.synced => '已同步 · 本机合并 ${session.merged} 项',
          ExchangeResult.reviewHere => '请打开双向同步核对变更',
          ExchangeResult.reviewThere => '等待对方核对',
        };
        complete = true;
      } finally {
        timer.cancel();
      }
    }
  } catch (_) {
    // Network failures are retried by the scheduler. Never store raw errors.
  }
  try {
    await store.setLedgerSchedule(
      plan.remote,
      plan.endpoint,
      expected: plan.id,
      status: status,
    );
  } on FormatException {
    // A newer run or revoked permission takes precedence.
    return (await store.ledgerSchedule())?.id != plan.id;
  }
  return complete;
}
