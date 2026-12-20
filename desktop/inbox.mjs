import { ImapFlow } from "imapflow";
import { randomUUID } from "node:crypto";
import { simpleParser } from "mailparser";
import nodemailer from "nodemailer";
import { mailAction } from "./organizer.mjs";
import { outlook, renewMailLogin } from "./mail-oauth.mjs";

const usesOAuth = (account) =>
  account?.provider === outlook ||
  (account?.provider === "Gmail" && !!account.clientId);

const active = new WeakMap();
function stopConnections(db, id) {
  const pending = active.get(db)?.get(id);
  if (!pending) return;
  active.get(db).delete(id);
  pending.controller.abort();
}

export function disconnectAccount(db, id) {
  db.remove(id);
  stopConnections(db, id);
}

export const providers = {
  Gmail: "imap.gmail.com",
  iCloud: "imap.mail.me.com",
  Yahoo: "imap.mail.yahoo.com",
  "QQ 邮箱": "imap.qq.com",
  "163 邮箱": "imap.163.com",
  "126 邮箱": "imap.126.com",
  腾讯企业邮箱: "imap.exmail.qq.com",
  阿里邮箱: "imap.aliyun.com",
  "自定义 IMAP": "",
};
export function normalizeAccount(data) {
  if (!Object.hasOwn(providers, data.provider)) throw Error("请选择邮件服务");
  const host =
    providers[data.provider] ||
    (typeof data.host === "string" ? data.host.trim().toLowerCase() : "");
  const address = String(data.address || "")
    .trim()
    .toLowerCase();
  if (
    !host ||
    host.length > 253 ||
    !/\.[a-z]{2,}$/.test(host) ||
    !host
      .split(".")
      .every((part) => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(part)) ||
    !/^[^<>\s@]+@[^<>\s@]+$/.test(address)
  )
    throw Error("请检查 IMAP 地址和邮箱");
  return { provider: data.provider, host, address };
}
export async function saveAccount(
  db,
  storage,
  data,
  { verify = connect, valid = () => true } = {},
) {
  const account = normalizeAccount(data);
  if (
    typeof data.password !== "string" ||
    !data.password.trim() ||
    !storage.isEncryptionAvailable()
  )
    throw Error("请检查邮箱授权码和系统钥匙串");
  const find = () =>
    db
      .list("account")
      .find((x) => x.address === account.address && x.host === account.host);
  const existing = find();
  if (usesOAuth(existing)) throw Error("请通过网页登录更新授权");
  await verify(account, data.password, () => true);
  const current = find();
  if (
    !valid() ||
    existing?.id !== current?.id ||
    existing?.revision !== current?.revision ||
    existing?.secret !== current?.secret
  )
    throw Error("邮箱状态已变化，请刷新后重试");
  db.put("account", {
    ...existing,
    ...account,
    revision: randomUUID(),
    secret: storage.encryptString(data.password).toString("base64"),
  });
  if (existing) stopConnections(db, existing.id);
}

export async function saveOAuthAccount(
  db,
  storage,
  account,
  previous,
  grant,
  signal,
  verify = connect,
) {
  signal.throwIfAborted();
  await verify(account, grant.access, () => true, signal);
  signal.throwIfAborted();
  const current = db
    .list("account")
    .find((x) => x.address === account.address && x.host === account.host);
  if (
    current?.id !== previous?.id ||
    current?.revision !== previous?.revision ||
    (current && current.provider !== account.provider)
  )
    throw Error("邮箱状态已变化");
  db.put("account", {
    ...previous,
    ...account,
    revision: randomUUID(),
    secret: storage.encryptString(JSON.stringify(grant)).toString("base64"),
  });
  if (previous) stopConnections(db, previous.id);
}

async function mailAccess(store, storage, account, secret, signal) {
  const grant = JSON.parse(secret);
  if (grant.expires > Date.now() + 180000) return grant.access;
  const next = await renewMailLogin(account, grant, signal);
  signal.throwIfAborted();
  if (store.get(account.id)?.secret !== account.secret)
    throw Error("邮箱已更新");
  store.put("account", {
    ...account,
    secret: storage.encryptString(JSON.stringify(next)).toString("base64"),
  });
  return next.access;
}

export async function connect(account, secret, run, signal) {
  const client = new ImapFlow({
    host: account.host,
    port: 993,
    secure: true,
    auth: usesOAuth(account)
      ? { user: account.address, accessToken: secret }
      : { user: account.address, pass: secret },
    logger: false,
    connectionTimeout: 15000,
    greetingTimeout: 12000,
    socketTimeout: 30000,
    disableAutoIdle: true,
    tls: { minVersion: "TLSv1.2" },
  });
  client.on("error", () => client.close());
  const close = () => client.close();
  signal?.addEventListener("abort", close, { once: true });
  try {
    await client.connect();
    signal?.throwIfAborted();
    await client.mailboxOpen("INBOX");
    signal?.throwIfAborted();
    return await run(client);
  } catch (e) {
    if (signal?.aborted) throw new MailError("邮箱已断开或授权已更新");
    if (e instanceof MailError) throw e;
    if (e.authenticationFailed && usesOAuth(account))
      throw Error("请重新登录邮箱或检查 IMAP 权限");
    if (e.authenticationFailed)
      throw Error("邮箱认证失败，请检查 IMAP 权限和应用专用密码");
    throw Error("无法完成邮箱操作，请检查网络、IMAP 地址与服务商授权");
  } finally {
    signal?.removeEventListener("abort", close);
    client.close();
  }
}
class MailError extends Error {}
const addressOf = (rows) => rows?.[0]?.address || "";
function header(row, validity) {
  const e = row.envelope || {};
  return {
    id: row.uid,
    validity,
    subject: e.subject || "(无主题)",
    received: +(row.internalDate || e.date || 0),
    sender: [e.from?.[0]?.name, addressOf(e.from)].filter(Boolean).join(" "),
    flagged: row.flags.has("\\Flagged"),
    read: row.flags.has("\\Seen"),
  };
}

export async function imapAction(client, data, account, signal) {
  const validity = String(client.mailbox.uidValidity);
  const { id, op, value } = data;
  if (op === "list") {
    if (!client.mailbox.exists) return [];
    const rows = [];
    for await (const row of client.fetch(
      Math.max(1, client.mailbox.exists - 49) + ":*",
      { uid: true, envelope: true, internalDate: true, flags: true },
    )) {
      rows.push(header(row, validity));
    }
    return rows.reverse();
  }
  if (!Number.isSafeInteger(id) || id < 1 || data.validity !== validity)
    throw new MailError("邮件列表已变化，请刷新");
  const query = {
    uid: true,
    envelope: true,
    flags: true,
    internalDate: true,
    size: true,
  };
  const row = await client.fetchOne(String(id), query, { uid: true });
  if (!row) throw new MailError("邮件已移动，请刷新");
  if (op === "read" || op === "flag") {
    const flag = op === "read" ? "\\Seen" : "\\Flagged";
    const method = value ? "messageFlagsAdd" : "messageFlagsRemove";
    signal?.throwIfAborted();
    await client[method](String(id), [flag], { uid: true });
    const updated = await client.fetchOne(String(id), query, { uid: true });
    if (!updated || updated.flags.has(flag) !== value)
      throw new MailError("标记未保存，请刷新");
    return header(updated, validity);
  }
  if (op === "body" || op === "original") {
    if (row.size > 8 * 1024 * 1024)
      throw new MailError("邮件大于 8 MB，请在原邮箱查看");
    const message = await client.fetchOne(
      String(id),
      { source: true },
      { uid: true },
    );
    const parsed = await simpleParser(message.source, {
      skipImageLinks: true,
      skipTextToHtml: true,
    });
    return {
      ...header(row, validity),
      body: (parsed.text || "").slice(0, 60000),
    };
  }
  if (op === "draft") {
    const folder = (await client.list()).find(
      (f) => f.specialUse === "\\Drafts" || f.flags?.has("\\Drafts"),
    );
    if (!folder) throw new MailError("未发现草稿箱，请在原邮箱回复");
    const envelope = row.envelope;
    const to = addressOf(envelope.replyTo) || addressOf(envelope.from);
    if (!to || !value?.trim()) throw new MailError("请核对收件人和回复内容");
    const composer = nodemailer.createTransport({
      streamTransport: true,
      buffer: true,
      newline: "unix",
      disableFileAccess: true,
      disableUrlAccess: true,
    });
    const draft = await composer.sendMail({
      from: account.address,
      to,
      subject: "Re: " + (envelope.subject || ""),
      inReplyTo: envelope.messageId,
      references: envelope.messageId,
      text: value,
    });
    signal?.throwIfAborted();
    if (
      !(await client.append(folder.path, draft.message, ["\\Draft", "\\Seen"]))
    )
      throw new MailError("保存失败，请检查草稿箱");
    return { saved: true };
  }
  throw new MailError("未知邮件操作");
}

export async function inboxAction(store, safeStorage, data) {
  if (data.account === "apple") return mailAction(data);
  const account = store.get(data.account);
  if (account?.kind !== "account") throw Error("请选择已连接的邮箱");
  if (
    data.revision !== undefined &&
    data.revision !== (account.revision ?? account.id)
  )
    throw new MailError("邮箱授权已变化，请刷新");
  let secret = safeStorage.decryptString(Buffer.from(account.secret, "base64"));
  if (!active.has(store)) active.set(store, new Map());
  const sessions = active.get(store);
  let session = sessions.get(account.id);
  if (!session) {
    session = { controller: new AbortController() };
    sessions.set(account.id, session);
  }
  const { signal } = session.controller;
  if (usesOAuth(account)) {
    try {
      session.renewal ??= mailAccess(
        store,
        safeStorage,
        account,
        secret,
        signal,
      ).finally(() => {
        session.renewal = null;
      });
      secret = await session.renewal;
      signal.throwIfAborted();
    } catch {
      throw new MailError("邮箱续期失败，请检查网络或重新登录");
    }
  }
  const result = await connect(
    account,
    secret,
    (client) => imapAction(client, data, account, signal),
    signal,
  );
  const current = store.get(account.id);
  if (
    signal.aborted ||
    !current ||
    current.revision !== account.revision ||
    (!usesOAuth(account) && current.secret !== account.secret)
  )
    throw new MailError("邮箱已断开或授权已更新");
  return result;
}
