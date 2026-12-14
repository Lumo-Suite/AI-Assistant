import { createServer } from "node:https";
import { networkInterfaces } from "node:os";
import { randomUUID, randomBytes, X509Certificate } from "node:crypto";
import { readFile } from "node:fs/promises";
import { basename } from "node:path";
import QRCode from "qrcode";
import selfsigned from "selfsigned";
import { verifyProject } from "./verify.mjs";
import { runTurn } from "./harness.mjs";
import { join } from "node:path";
import { projectTurn } from "./project.mjs";

export function addresses() {
  return Object.values(networkInterfaces())
    .flat()
    .filter(
      (i) =>
        i.family === "IPv4" &&
        !i.internal &&
        /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)/.test(
          i.address,
        ),
    )
    .map((i) => i.address);
}
export async function startRemote({
  host,
  root,
  home,
  profile,
  approve,
  approveTest,
  changed,
  run = projectTurn,
  encode = QRCode.toDataURL,
}) {
  const personal = root === null;
  const conversation = randomUUID();
  let resume = false;
  async function ask({ text, signal }) {
    const result = await runTurn({
      home: join(home, "mobile", conversation),
      id: conversation,
      signal,
      input: text,
      resume,
      tools: {},
      config: {
        ...profile,
        chatOnly: true,
        prompt:
          "你是个人助理，帮助用户规划日程、旅行、整理信息和起草邮件。你只能提供文字建议，无法访问文件、实时查询、预订、发送或设置提醒。明确指出待核实事项。",
      },
      invoke: async () => "",
    });
    resume = true;
    return result;
  }
  const pair = randomBytes(24).toString("base64url");
  const expires = Date.now() + 5 * 60000;
  const certificate = await selfsigned.generate(
    [{ name: "commonName", value: "AI Assistant" }],
    {
      keySize: 2048,
      algorithm: "sha256",
      extensions: [
        { name: "subjectAltName", altNames: [{ type: 7, ip: host }] },
      ],
    },
  );
  const fingerprint = new X509Certificate(certificate.cert).fingerprint256;
  const html = await readFile(new URL("./phone.html", import.meta.url));
  let session,
    connecting = false,
    stopped = false,
    controller,
    pending,
    origin;
  const submitted = new Set();
  const state = {
    taskId: null,
    revision: 0,
    changes: [],
    verification: "",
    personal,
    project: personal ? "个人问答" : basename(root),
    status: "空闲",
    text: "",
    steps: [],
    result: "",
    review: null,
    device: "",
  };
  function update(changes) {
    Object.assign(state, changes);
    state.revision++;
    changed();
  }
  function decide(id, allow) {
    if (!pending || id !== state.review?.id) throw Error("审批已失效");
    const answer = pending;
    pending = null;
    update({ review: null, status: "执行中" });
    answer(allow === true);
  }
  function cancel() {
    controller?.abort();
    if (pending) decide(state.review.id, false);
  }
  async function start(text, taskId = randomUUID()) {
    if (
      stopped ||
      controller ||
      typeof text !== "string" ||
      !text.trim() ||
      text.length > 8000
    )
      throw Error("请检查任务内容和运行状态");
    controller = new AbortController();
    const { signal } = controller;
    update({
      taskId,
      status: "执行中",
      text,
      steps: [],
      result: "",
      changes: [],
      verification: "",
    });
    try {
      const result = await (personal ? ask : run)({
        root,
        home,
        profile,
        text,
        signal,
        saved: (path) =>
          update({ changes: [...new Set([...state.changes, path])] }),
        progress: (step) =>
          update({ steps: [...state.steps.slice(-49), step] }),
        review: (path, diff) =>
          new Promise((resolve, reject) => {
            if (signal.aborted || pending) {
              reject(Error("审批不可用"));
              return;
            }
            pending = resolve;
            update({
              status: "等待审批",
              review: { id: randomUUID(), path, diff },
            });
          }),
      });
      signal.throwIfAborted();
      update({ status: "已完成", result });
    } catch (error) {
      update({
        status: signal.aborted ? "已取消" : "失败",
        result: signal.aborted ? "" : error.message.slice(0, 400),
      });
    } finally {
      if (pending) {
        pending(false);
        pending = null;
      }
      controller = null;
      update({ review: null });
    }
  }
  async function verify(taskId) {
    controller = new AbortController();
    const { signal } = controller;
    update({ taskId, status: "等待 Mac 确认", verification: "" });
    try {
      const result = await verifyProject({
        root,
        signal,
        approve: async (details) => {
          const accepted = await approveTest(details);
          if (accepted && !signal.aborted) update({ status: "测试中" });
          return accepted;
        },
      });
      signal.throwIfAborted();
      update({
        status: result.ok ? "测试通过" : "测试失败",
        verification: result.output,
      });
    } catch (error) {
      update({
        status: signal.aborted ? "已取消" : "未执行测试",
        verification: signal.aborted ? "" : error.message,
      });
    } finally {
      controller = null;
    }
  }
  const server = createServer(
    { key: certificate.private, cert: certificate.cert, minVersion: "TLSv1.2" },
    async (req, res) => {
      res.setHeader("Cache-Control", "no-store");
      res.setHeader(
        "Content-Security-Policy",
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'",
      );
      res.setHeader("Referrer-Policy", "no-referrer");
      const reply = (status, data) => {
        res
          .writeHead(status, { "Content-Type": "application/json" })
          .end(JSON.stringify(data));
      };
      if (stopped || "https://" + req.headers.host !== origin)
        return reply(403, { error: "地址无效" });
      if (req.method === "GET" && req.url === "/") {
        res
          .writeHead(200, { "Content-Type": "text/html; charset=utf-8" })
          .end(html);
        return;
      }
      if (
        req.method !== "POST" ||
        req.headers.origin !== origin ||
        req.headers["content-type"] !== "application/json"
      )
        return reply(403, { error: "请求无效" });
      try {
        let raw = "";
        for await (const chunk of req.setEncoding("utf8")) {
          raw += chunk;
          if (raw.length > 16000) throw Error("任务过长");
        }
        const input = JSON.parse(raw);
        if (req.url === "/pair") {
          if (
            stopped ||
            session ||
            connecting ||
            input.code !== pair ||
            Date.now() > expires
          )
            return reply(403, { error: "配对已失效" });
          connecting = true;
          const device = req.socket.remoteAddress;
          let ok;
          try {
            ok = await approve(device);
          } finally {
            connecting = false;
          }
          if (!ok || stopped || Date.now() > expires)
            return reply(403, { error: "配对未批准" });
          session = randomBytes(32).toString("base64url");
          update({ device });
          return reply(200, { session });
        }
        if (!session || req.headers.authorization !== "Bearer " + session)
          return reply(403, { error: "连接已失效" });
        if (req.url === "/start" || req.url === "/verify") {
          if (
            typeof input.id !== "string" ||
            !/^[a-f0-9-]{36}$/i.test(input.id)
          )
            return reply(400, { error: "缺少请求编号" });
          if (!submitted.has(input.id)) {
            if (controller) return reply(409, { error: "当前任务仍在运行" });
            if (
              req.url === "/start" &&
              (typeof input.text !== "string" ||
                !input.text.trim() ||
                input.text.length > 8000)
            )
              return reply(400, { error: "任务内容无效" });
            if (req.url === "/verify" && (personal || !approveTest))
              return reply(400, { error: "项目测试不可用" });
            submitted.add(input.id);
            if (req.url === "/verify") void verify(input.id);
            else void start(input.text, input.id);
          }
        } else if (req.url === "/review") decide(input.id, input.allow);
        else if (req.url === "/cancel") {
          if (input.id === state.taskId) cancel();
        } else if (req.url === "/status") {
          if (input.revision === state.revision)
            return reply(200, { unchanged: true });
        } else return reply(404, { error: "操作不存在" });
        reply(200, state);
      } catch (error) {
        reply(400, { error: "操作失败，请刷新任务状态" });
      }
    },
  );
  await new Promise((resolve, reject) =>
    server.once("error", reject).listen(0, host, resolve),
  );
  origin = "https://" + host + ":" + server.address().port;
  const qr = await encode(
    origin + "/#" + pair + "." + fingerprint.replaceAll(":", ""),
    { width: 240, margin: 2 },
  );
  return {
    origin,
    decide,
    cancel,
    start,
    snapshot: () => ({
      ...state,
      origin,
      fingerprint,
      qr: session ? "" : qr,
      expires,
    }),
    close() {
      stopped = true;
      session = null;
      cancel();
      server.close();
      server.closeAllConnections();
    },
  };
}
