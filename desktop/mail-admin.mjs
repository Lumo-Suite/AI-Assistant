import { createServer } from "node:http";
import { randomBytes } from "node:crypto";
import { readFile } from "node:fs/promises";
import { providers, normalizeAccount, saveAccount } from "./inbox.mjs";

const lifetime = 15 * 60 * 1000;
const token = () => randomBytes(32).toString("base64url");
const supported = Object.keys(providers).filter((name) => providers[name]);

export async function openMailAdmin({ db, storage, emit, verify }) {
  const page = await readFile(
    new URL("../dist/webmail.html", import.meta.url),
    "utf8",
  );
  const files = new Map([["/", ["text/html", page]]]);
  for (const [, path, ext] of page.matchAll(
    /(?:src|href)="\.\/(assets\/[\w.-]+\.(js|css))"/g,
  )) {
    files.set("/" + path, [
      ext === "js" ? "text/javascript" : "text/css",
      await readFile(new URL("../dist/" + path, import.meta.url)),
    ]);
  }
  const expires = Date.now() + lifetime;
  let ticket = token(),
    session,
    origin,
    closed = false;
  const active = () => !closed && Date.now() < expires;
  const state = () => ({
    expires,
    providers: supported,
    accounts: db
      .list("account")
      .map(({ id, provider, address, revision }) => ({
        id,
        provider,
        address,
        revision: revision ?? id,
      })),
  });
  const server = createServer({ requestTimeout: 15000 }, async (req, res) => {
    const reply = (status, data, type = "application/json") => {
      res.writeHead(status, {
        "Content-Type": type + "; charset=utf-8",
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
        "Referrer-Policy": "no-referrer",
        "Content-Security-Policy":
          "default-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'; object-src 'none'",
      });
      res.end(type === "application/json" ? JSON.stringify(data) : data);
    };
    const deny = () => reply(403, { error: "管理已结束，请从桌面端重新打开" });
    try {
      if (!active() || "http://" + req.headers.host !== origin) return deny();
      if (req.method === "GET" && files.has(req.url)) {
        const [type, body] = files.get(req.url);
        return reply(200, body, type);
      }
      if (
        req.method !== "POST" ||
        req.url !== "/mail" ||
        req.headers.origin !== origin ||
        req.headers["content-type"] !== "application/json"
      )
        return deny();
      let raw = "";
      req.setEncoding("utf8");
      for await (const chunk of req) {
        raw += chunk;
        if (raw.length > 8192) return reply(413, { error: "输入过长" });
      }
      if (!active()) return deny();
      const data = JSON.parse(raw);
      if (ticket && data.op === "open" && data.ticket === ticket) {
        ticket = null;
        session = token();
        return reply(200, { ...state(), session });
      }
      if (!session || req.headers.authorization !== "Bearer " + session)
        return deny();
      if (data.op === "ping") return reply(200, {});
      if (data.op === "close") {
        res.once("finish", close);
        return reply(200, {});
      }
      if (data.op === "list") return reply(200, state());
      const stale = () =>
        reply(409, { error: "邮箱状态已变化，请刷新列表后重试" });
      if (data.op === "update" || data.op === "remove") {
        const row = db.list("account").find((a) => a.id === data.id);
        if (!row || (row.revision ?? row.id) !== data.revision) return stale();
        if (data.op === "remove") {
          db.remove(row.id);
          emit();
          return reply(200, state());
        }
        data.provider = row.provider;
        data.address = row.address;
      } else if (data.op !== "add") return deny();
      if (
        !supported.includes(data.provider) ||
        typeof data.address !== "string" ||
        data.address.length > 254 ||
        typeof data.password !== "string" ||
        !data.password.trim()
      )
        return reply(400, { error: "请检查邮件服务、地址和授权码" });
      const account = normalizeAccount(data);
      if (
        data.op === "add" &&
        db
          .list("account")
          .some((x) => x.address === account.address && x.host === account.host)
      )
        return reply(409, { error: "此邮箱已添加，请选择更新授权" });
      await saveAccount(db, storage, data, { verify, valid: active });
      emit();
      reply(200, state());
    } catch {
      reply(400, {
        error: "未能保存，请核对邮箱地址、IMAP 授权码、网络及系统钥匙串",
      });
    }
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  origin = "http://127.0.0.1:" + server.address().port;
  const timer = setTimeout(close, lifetime);
  function close() {
    if (closed) return;
    closed = true;
    clearTimeout(timer);
    server.close();
    server.closeAllConnections();
    emit();
  }
  return { url: origin + "/#" + ticket, active, close };
}
