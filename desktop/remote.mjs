import { createServer } from "node:https";
import { networkInterfaces } from "node:os";
import { randomUUID, randomBytes, X509Certificate } from "node:crypto";
import { readFile } from "node:fs/promises";
import { basename } from "node:path";
import QRCode from "qrcode";
import selfsigned from "selfsigned";
import { verifyProject, diagnose } from "./verify.mjs";
import { buildProject, buildChoices } from "./build-project.mjs";
import { runTurn } from "./harness.mjs";
import { join } from "node:path";
import { projectTurn, revertEdit } from "./project.mjs";
import { githubRepository, githubWorkspace } from "./github.mjs";
import { exportTable, tableSource } from "./web-table.mjs";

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
  approveBuild,
  approveTable,
  fetchTable,
  approveGithub,
  onComplete,
  recovery,
  changed,
  run = projectTurn,
  encode = QRCode.toDataURL,
}) {
  const personal = root === null;
  const journal = personal ? null : recovery;
  let deferred = journal?.load() ?? [];
  let activeJob = null;
  let recoveryError = "";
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
  const submitted = new Set(deferred.map((job) => job.taskId));
  const repository =
    !personal && approveGithub
      ? await githubRepository(root).catch(() => null)
      : null;
  const github = repository
    ? githubWorkspace({
        root,
        approve: approveGithub,
        notify: (status) => {
          if (!stopped) onComplete?.(basename(root), status);
        },
      })
    : null;
  const githubController = new AbortController();
  async function collaborate(data, phone = false) {
    if (stopped || !github || (await githubRepository(root)) !== repository)
      throw Error("GitHub 项目不可用，请重新配对");
    return github(data, { phone, signal: githubController.signal });
  }
  const edits = [];
  let reverting = false;
  async function undo(id, approve) {
    if (stopped || controller || reverting) throw Error("请等待当前任务结束");
    const edit = edits.find((entry) => entry.id === id);
    if (!edit || edits.find((entry) => entry.path === edit.path) !== edit)
      throw Error("请先撤销该路径最近的改动");
    reverting = true;
    controller = new AbortController();
    const { signal } = controller;
    update({
      status: "等待 Mac 确认",
      text: "撤销 · " + edit.path,
      taskId: randomUUID(),
      steps: [],
      result: "",
      changes: [],
      artifacts: [],
      verification: "",
    });
    try {
      await revertEdit({ root, signal, approve }, edit);
      if (!stopped) edits.splice(edits.indexOf(edit), 1);
      update({ status: "已撤销", result: edit.path });
    } catch (error) {
      update({
        status: "未撤销",
        result: signal.aborted ? "" : error.message,
      });
    } finally {
      reverting = false;
      finish("undo");
    }
  }
  const state = {
    tables: !personal && Boolean(approveTable),
    github: Boolean(github),
    builds: approveBuild && !personal ? await buildChoices(root) : {},
    artifacts: [],
    taskId: null,
    queue: [],
    recent: [],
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
  function checkpoint(active, queue, held = deferred) {
    if (!journal) return;
    try {
      journal.save([...held, ...(active ? [active] : []), ...queue]);
      recoveryError = "";
    } catch {
      recoveryError =
        "恢复记录保存失败，请检查钥匙串和磁盘空间，核对已执行的操作";
      changed();
      throw Error(recoveryError);
    }
  }
  function launch(job, remaining, held = deferred) {
    const active = { ...job, started: true };
    checkpoint(active, remaining, held);
    activeJob = active;
    deferred = held;
    state.queue = remaining;
    if (job.type === "verify") void verify(job.taskId);
    else if (job.type === "build") void build(job.taskId, job.target);
    else void start(job.text, job.taskId, job.type === "table" ? job : null);
  }
  function recover(id, discard) {
    const job = deferred.find((j) => j.taskId === id);
    if (!job || stopped) throw Error("待恢复任务已变化");
    const rest = deferred.filter((j) => j !== job);
    if (discard) {
      checkpoint(activeJob, state.queue, rest);
      deferred = rest;
      changed();
      return;
    }
    if (!session || controller || reverting)
      throw Error("请先配对并等待当前任务结束");
    if (job.type === "build" && !Object.hasOwn(state.builds, job.target))
      throw Error("当前项目不支持该构建目标");
    if (job.type === "verify" && !approveTest) throw Error("项目测试不可用");
    if (job.type === "table" && !state.tables) throw Error("网页表格不可用");
    launch(job, [], rest);
  }
  function decide(id, allow) {
    if (!pending || id !== state.review?.id) throw Error("审批已失效");
    const answer = pending;
    pending = null;
    update({ review: null, status: "执行中" });
    answer(allow === true);
  }
  function remember(job) {
    if (personal || stopped) return;
    update({
      recent: [{ ...job, ended: Date.now() }, ...state.recent].slice(0, 15),
    });
  }
  function cancel(id = state.taskId) {
    if (id !== state.taskId) {
      const job = state.queue.find((row) => row.taskId === id);
      if (!job) return;
      const remaining = state.queue.filter((row) => row !== job);
      checkpoint(activeJob, remaining);
      state.queue = remaining;
      remember({
        ...job,
        status: "已取消",
        result: "",
        steps: [],
        changes: [],
        verification: "",
      });
      return;
    }
    controller?.abort();
    if (pending) decide(state.review.id, false);
  }
  function finish(type, target) {
    controller = null;
    const { taskId, status, text, result, steps, changes, verification } =
      state;
    const work = type === "start" || type === "table";
    remember({
      taskId,
      status,
      type,
      text,
      target,
      ...(type === "table"
        ? { url: activeJob.url, index: activeJob.index }
        : {}),
      artifacts: state.artifacts,
      result: result.slice(0, 32000),
      steps,
      changes: work ? changes : [],
      verification,
    });
    if (!stopped && !personal) {
      try {
        onComplete?.(state.project, status);
      } catch {
        /* Notification delivery must not interrupt the queue. */
      }
    }
    if (stopped) return;
    activeJob = null;
    try {
      const [job, ...rest] = state.queue;
      if (job) launch(job, rest);
      else checkpoint(null, []);
    } catch {
      deferred = [...deferred, ...state.queue];
      update({ queue: [] });
    }
  }
  async function start(text, taskId = randomUUID(), table = null) {
    if (
      stopped ||
      reverting ||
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
      status: table ? "等待 Mac 确认" : "执行中",
      artifacts: [],
      text,
      steps: [],
      result: "",
      changes: [],
      verification: "",
    });
    try {
      const context = {
        root,
        home,
        profile,
        text,
        signal,
        record: (edit) => {
          if (stopped) return;
          edits.unshift({ ...edit, id: randomUUID(), taskId });
          if (edits.length > 20) edits.pop();
        },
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
      };
      let result;
      if (table) {
        const artifact = await exportTable(
          {
            ...context,
            approve: async (url, index) => {
              const yes = await approveTable(url, index);
              signal.throwIfAborted();
              if (yes) update({ status: "执行中" });
              return yes;
            },
          },
          table,
          fetchTable,
        );
        result =
          "表格已导出 · " + artifact.rows + " 行 · " + artifact.columns + " 列";
        update({
          changes: [artifact.path],
          artifacts: [artifact],
          verification: "CSV 已核验",
        });
      } else result = await (personal ? ask : run)(context);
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
      update({ review: null });
      finish(table ? "table" : "start");
    }
  }
  async function build(taskId, target) {
    controller = new AbortController();
    const { signal } = controller;
    update({
      taskId,
      status: "等待 Mac 确认",
      text: "构建 · " + state.builds[target],
      result: "",
      steps: [],
      changes: [],
      artifacts: [],
      verification: "",
    });
    try {
      const { ok, output, artifacts } = await buildProject({
        root,
        target,
        signal,
        approve: approveBuild,
        progress: (step) =>
          update({ status: "构建中", steps: [...state.steps, step] }),
      });
      signal.throwIfAborted();
      update({
        status: ok ? "构建通过" : "构建失败",
        result: ok ? "" : diagnose(output),
        verification: output,
        artifacts,
      });
    } catch (error) {
      update({
        status: signal.aborted ? "已取消" : "构建失败",
        verification: signal.aborted ? "" : error.message,
      });
    } finally {
      finish("build", target);
    }
  }
  async function verify(taskId) {
    controller = new AbortController();
    const { signal } = controller;
    update({
      taskId,
      status: "等待 Mac 确认",
      text: "项目测试",
      artifacts: [],
      result: "",
      steps: [],
      changes: [],
      verification: "",
    });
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
        result: result.ok ? "" : diagnose(result.output),
        verification: result.output,
      });
    } catch (error) {
      update({
        status: signal.aborted ? "已取消" : "未执行测试",
        verification: signal.aborted ? "" : error.message,
      });
    } finally {
      finish("verify");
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
        if (req.url === "/github") {
          try {
            const result = await collaborate(input, true);
            if (!stopped) return reply(200, result);
            return;
          } catch (error) {
            return reply(400, {
              error: error.message?.match(
                /^(请|Mac|GitHub|PR|操作|目标|分支|项目|仓库|写入|请求|仅支持)/,
              )
                ? error.message
                : "GitHub 操作失败，请刷新后核对",
            });
          }
        }
        if (
          req.url === "/start" ||
          req.url === "/table" ||
          req.url === "/verify" ||
          req.url === "/build"
        ) {
          if (
            typeof input.id !== "string" ||
            !/^[a-f0-9-]{36}$/i.test(input.id)
          )
            return reply(400, { error: "缺少请求编号" });
          if (!submitted.has(input.id)) {
            if (reverting)
              return reply(409, { error: "正在撤销改动，请稍后重试" });
            if (controller && (personal || input.enqueue !== true))
              return reply(409, { error: "当前任务仍在运行" });
            if (state.queue.length >= 10)
              return reply(409, { error: "排队已满，请稍后重试" });
            if (
              req.url === "/start" &&
              (typeof input.text !== "string" ||
                !input.text.trim() ||
                input.text.length > 8000)
            )
              return reply(400, { error: "任务内容无效" });
            if (req.url === "/verify" && (personal || !approveTest))
              return reply(400, { error: "项目测试不可用" });
            if (
              req.url === "/build" &&
              (typeof input.target !== "string" ||
                !Object.hasOwn(state.builds, input.target))
            )
              return reply(400, { error: "构建目标不可用" });
            const type = req.url.slice(1);
            if (type === "table") {
              if (
                !state.tables ||
                !Number.isInteger(input.index) ||
                input.index < 1 ||
                input.index > 100
              )
                return reply(400, { error: "请检查网页表格权限与序号" });
              try {
                input.url = tableSource(input.url);
              } catch (error) {
                return reply(400, { error: error.message });
              }
            }
            const job = {
              ...(type === "table"
                ? { url: input.url, index: input.index }
                : {}),
              taskId: input.id,
              type,
              created: Date.now(),
              text:
                type === "start"
                  ? input.text
                  : type === "build"
                    ? "构建 · " + state.builds[input.target]
                    : type === "table"
                      ? "网页表格 · 第 " + input.index + " 张 · " + input.url
                      : "项目测试",
              target: type === "build" ? input.target : undefined,
            };
            try {
              if (controller) {
                const queue = [...state.queue, job];
                checkpoint(activeJob, queue);
                update({ queue });
              } else launch(job, []);
            } catch {
              return reply(409, { error: "Mac 未能保存任务，请检查恢复记录" });
            }
            submitted.add(input.id);
          }
        } else if (req.url === "/review") decide(input.id, input.allow);
        else if (req.url === "/cancel") {
          if (typeof input.id === "string") cancel(input.id);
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
  let qr;
  try {
    qr = await encode(
      origin + "/#" + pair + "." + fingerprint.replaceAll(":", ""),
      { width: 240, margin: 2 },
    );
  } catch (error) {
    server.close();
    server.closeAllConnections();
    throw error;
  }
  return {
    origin,
    decide,
    undo,
    collaborate,
    cancel,
    recover,
    start,
    snapshot: () => ({
      ...state,
      running: Boolean(controller),
      jobType: activeJob?.type ?? null,
      deferred,
      recoveryError,
      edits: edits.map(({ id, path, kind, before, taskId }) => ({
        id,
        path,
        taskId,
        remove: !before,
        kind,
      })),
      origin,
      fingerprint,
      qr: session ? "" : qr,
      expires,
    }),
    close({ preserve = false } = {}) {
      if (stopped) return;
      if (!preserve && (state.queue.length || activeJob || recoveryError)) {
        try {
          checkpoint(null, []);
        } catch {
          /* Always revoke the pairing. */
        }
      }
      stopped = true;
      githubController.abort();
      edits.length = 0;
      state.queue = [];
      state.recent = [];
      session = null;
      cancel();
      server.close();
      server.closeAllConnections();
    },
  };
}
