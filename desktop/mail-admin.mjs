import { createServer } from "node:http";
import { randomBytes } from "node:crypto";
import { readFile } from "node:fs/promises";
import {
  providers,
  normalizeAccount,
  saveAccount,
  saveOAuthAccount,
  disconnectAccount,
} from "./inbox.mjs";
import { outlook, outlookHost, beginMailLogin } from "./mail-oauth.mjs";
import { saveModel, testModel } from "./model-settings.mjs";

const lifetime = 15 * 60 * 1000;
const token = () => randomBytes(32).toString("base64url");
const supported = Object.keys(providers);

export async function openMailAdmin({
  language,
  db,
  storage,
  emit,
  verify,
  savePreferences,
  getRemote = () => null,
  stopRemote,
}) {
  const connections = new WeakMap();
  function remoteSummary() {
    const remote = getRemote();
    if (!remote) return null;
    if (!connections.has(remote)) connections.set(remote, token());
    const row = remote.snapshot();
    // Keep private prompts, pairing QR, source code and results on the desktop.
    return {
      connection: connections.get(remote),
      project: row.project,
      device: row.device,
      expires: row.expires,
      status: row.status,
      taskId: row.running ? row.taskId : null,
      type: row.jobType,
      steps: row.steps.length,
      recovery: row.deferred.length,
      recoveryError: Boolean(row.recoveryError),
      queue: row.queue.map(({ taskId, type, created }) => ({
        taskId,
        type,
        created,
      })),
      recent: row.recent.map(({ taskId, type, status, ended }) => ({
        taskId,
        type,
        status,
        ended,
      })),
    };
  }
  const stop = new AbortController();
  const current = () => {
    const models = db.list("model");
    const selected = db.get("prefs")?.modelId;
    return models.find((m) => m.id === selected)?.id ?? models[0]?.id ?? null;
  };
  const page = await readFile(
    new URL("../dist/webmail.html", import.meta.url),
    "utf8",
  );
  const titles = new Map([
    ["en", "Mail accounts"],
    ["zh-CN", "邮箱管理"],
    ["ja", "メール管理"],
    ["es", "Cuentas de correo"],
  ]);
  const lang = titles.has(language) ? language : "en";
  const html = page
    .replace('lang="en"', `lang="${lang}"`)
    .replace("<title>AI Assistant", `<title>${titles.get(lang)} · AI Assistant`);
  const files = new Map([["/", ["text/html", html]]]);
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
  const googleClientId = process.env.GOOGLE_MAIL_CLIENT_ID || "";
  const googleSecret = process.env.GOOGLE_MAIL_CLIENT_SECRET || "";
  let login;
  function cancelLogin() {
    login?.controller.abort();
    login = undefined;
  }
  const state = () => ({
    expires,
    activeModel: current(),
    models: db
      .list("model")
      .map(({ id, revision, model, url, vision, secret }) => ({
        id,
        revision: revision ?? id,
        model,
        url,
        vision: !!vision,
        hasKey: !!secret,
      })),
    providers: [supported[0], outlook, ...supported.slice(1)],
    microsoftClientId: process.env.MICROSOFT_CLIENT_ID || "",
    googleClientId,
    googleConfigured: !!googleClientId && !!googleSecret,
    accounts: db
      .list("account")
      .map(({ id, provider, address, host, revision, clientId }) => ({
        id,
        clientId,
        provider,
        address,
        host,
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
      if (!active()) return deny();
      if (
        req.method === "GET" &&
        ["/google", "/microsoft"].includes(req.url.split("?")[0])
      ) {
        const job = login;
        if (
          !job ||
          "http://" + req.headers.host + req.url.split("?")[0] !== job.redirect
        )
          return reply(400, "登录已失效，请返回管理页。", "text/plain");
        const query = new URL(req.url, job.redirect).searchParams;
        if (
          !job?.flow ||
          job.status !== "waiting" ||
          query.get("state") !== job.flow.state
        )
          return reply(400, "登录已失效，请返回管理页。", "text/plain");
        job.status = "checking";
        const signal = AbortSignal.any([
          job.controller.signal,
          AbortSignal.timeout(Math.max(1, expires - Date.now())),
        ]);
        try {
          const grant = await job.flow.exchange(query, signal);
          await saveOAuthAccount(
            db,
            storage,
            job.account,
            job.previous,
            grant,
            signal,
            verify,
          );
          job.status = "success";
          emit();
          return reply(200, "邮箱已连接，可关闭此标签页。", "text/plain");
        } catch {
          job.status = "failed";
          return reply(400, "登录取消或验证失败，请返回管理页。", "text/plain");
        }
      }
      if ("http://" + req.headers.host !== origin) return deny();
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
      if (data.op === "remoteStatus")
        return reply(200, { remote: remoteSummary() });
      if (data.op === "remoteCancel" || data.op === "remoteStop") {
        const view = remoteSummary();
        const conflict = () =>
          reply(409, { error: "连接或任务已变化，请核对后重试", remote: view });
        if (
          !view ||
          view.connection !== data.connection ||
          view.device !== data.device
        )
          return conflict();
        try {
          if (data.op === "remoteStop") {
            if (
              data.taskId !== view.taskId ||
              JSON.stringify(data.queue) !==
                JSON.stringify(view.queue.map((j) => j.taskId))
            )
              return conflict();
            stopRemote();
          } else {
            if (
              typeof data.taskId !== "string" ||
              !(data.queued === true
                ? view.queue.some((j) => j.taskId === data.taskId)
                : view.taskId === data.taskId)
            )
              return conflict();
            getRemote().cancel(data.taskId);
          }
          return reply(200, { remote: remoteSummary() });
        } catch {
          return reply(409, {
            error: "操作未完成，请在桌面端核对恢复记录",
            remote: remoteSummary(),
          });
        }
      }
      if (data.op === "close") {
        res.once("finish", close);
        return reply(200, {});
      }
      if (data.op === "list") return reply(200, state());
      if (
        ["modelSave", "modelTest", "modelSelect", "modelRemove"].includes(
          data.op,
        )
      ) {
        const item = db.list("model").find((m) => m.id === data.id);
        const selected = current();
        if (
          (data.id !== undefined &&
            (!item || (item.revision ?? item.id) !== data.revision)) ||
          selected !== data.activeModel
        )
          return reply(409, { error: "模型已变化，请刷新后重试" });
        if (data.op === "modelSelect" || data.op === "modelRemove") {
          if (!item) return reply(400, { error: "请选择模型" });
          if (data.op === "modelSelect") savePreferences({ modelId: item.id });
          else {
            if (item.id === selected && db.list("model").length > 1)
              return reply(409, { error: "请先将其他模型设为默认" });
            db.remove(item.id);
            if (item.id === selected) savePreferences({ modelId: null });
          }
        } else {
          try {
            if (data.op === "modelTest") {
              await testModel(storage, data, item, stop.signal);
              return reply(200, { ok: true });
            }
            const profile = saveModel(db, storage, data, item);
            if (!selected || db.get("prefs")?.modelId !== selected)
              savePreferences({ modelId: selected ?? profile.id });
          } catch {
            return reply(400, {
              error:
                data.op === "modelTest"
                  ? "连接未成功，请检查地址、模型名称和密钥"
                  : "保存失败，请检查服务地址、模型名称和系统钥匙串",
            });
          }
        }
        emit();
        return reply(200, state());
      }
      const stale = () =>
        reply(409, { error: "邮箱状态已变化，请刷新列表后重试" });
      if (data.op === "mailLoginStart") {
        if (login) return reply(409, { error: "已有登录正在进行" });
        if (![outlook, "Gmail"].includes(data.provider)) return deny();
        const google = data.provider === "Gmail";
        const host = google ? providers.Gmail : outlookHost;
        const address =
          typeof data.address === "string"
            ? data.address.trim().toLowerCase()
            : "";
        const clientId =
          typeof data.clientId === "string" ? data.clientId.trim() : "";
        if (
          address.length > 254 ||
          !/^[^<>\s@]+@[^<>\s@]+$/.test(address) ||
          !storage.isEncryptionAvailable()
        )
          return reply(400, { error: "请检查邮箱地址和系统钥匙串" });
        const previous = db
          .list("account")
          .find((x) => x.host === host && x.address === address);
        if (
          previous
            ? previous.provider !== data.provider ||
              previous.id !== data.id ||
              previous.revision !== data.revision
            : data.id !== undefined
        )
          return stale();
        const job = (login = {
          controller: new AbortController(),
          previous,
          account: { provider: data.provider, host, address, clientId },
          redirect: google
            ? origin + "/google"
            : "http://localhost:" + server.address().port + "/microsoft",
        });
        try {
          let clientSecret;
          if (google) {
            clientSecret =
              typeof data.clientSecret === "string"
                ? data.clientSecret.trim()
                : "";
            if (!clientSecret && clientId === googleClientId)
              clientSecret = googleSecret;
            if (!clientSecret && previous?.clientId === clientId)
              clientSecret = JSON.parse(
                storage.decryptString(Buffer.from(previous.secret, "base64")),
              ).clientSecret;
          }
          job.flow = await beginMailLogin(
            job.account,
            job.redirect,
            clientSecret,
          );
          if (login !== job || !active()) return deny();
          job.status = "waiting";
          return reply(200, { url: job.flow.url });
        } catch {
          if (login === job) cancelLogin();
          return reply(400, {
            error: google
              ? "请核对 Google 桌面客户端 ID 和密钥"
              : "请核对 Microsoft 应用 ID",
          });
        }
      }
      if (data.op === "mailLoginStatus" || data.op === "mailLoginCancel") {
        const status = login?.status;
        if (
          data.op === "mailLoginStatus" &&
          (status === "waiting" || status === "checking")
        )
          return reply(200, { pending: true });
        const service =
          login?.account.provider === "Gmail" ? "Google" : "Microsoft";
        cancelLogin();
        if (status === "failed")
          return reply(400, {
            error:
              service + " 登录取消或验证失败，请核对邮箱、应用配置和 IMAP 权限",
          });
        return reply(200, { ...state(), connected: status === "success" });
      }
      if (data.op === "update" || data.op === "remove") {
        const row = db.list("account").find((a) => a.id === data.id);
        if (!row || (row.revision ?? row.id) !== data.revision) return stale();
        if (data.op === "remove") {
          disconnectAccount(db, row.id);
          emit();
          return reply(200, state());
        }
        if (row.clientId)
          return reply(400, { error: "请使用网页登录更新授权" });
        data.provider = row.provider;
        data.address = row.address;
        data.host = row.host;
      } else if (data.op !== "add") return deny();
      if (
        !supported.includes(data.provider) ||
        typeof data.address !== "string" ||
        data.address.length > 254 ||
        typeof data.password !== "string" ||
        !data.password.trim()
      )
        return reply(400, { error: "请检查邮件服务、地址和授权码" });
      let account;
      try {
        account = normalizeAccount(data);
      } catch {
        return reply(400, {
          error: "请检查邮箱地址和 IMAP 主机名，主机名不含协议、端口或路径",
        });
      }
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
    cancelLogin();
    stop.abort();
    clearTimeout(timer);
    server.close();
    server.closeAllConnections();
    emit();
  }
  return { url: origin + "/#" + ticket, active, close };
}
