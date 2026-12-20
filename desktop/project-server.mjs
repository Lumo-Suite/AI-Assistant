import { mkdtemp, realpath, stat, rm } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join, parse, sep } from "node:path";
import { createInterface } from "node:readline/promises";
import { randomInt } from "node:crypto";
import QRCode from "qrcode";
import { addresses, startRemote } from "./remote.mjs";
import { serverRecovery } from "./server-recovery.mjs";

export async function serverOptions(
  directory,
  host,
  env = process.env,
  hosts = addresses(),
) {
  if (!directory || !host || !hosts.includes(host))
    throw Error("请选择项目目录和本机内网地址");
  const root = await realpath(directory);
  if (
    !(await stat(root)).isDirectory() ||
    root === parse(root).root ||
    root === (await realpath(homedir())) ||
    /[\p{Cc}\p{Cf}]/u.test(root)
  )
    throw Error("请选择单个项目目录");
  const temp = await realpath(tmpdir());
  if (temp === root || temp.startsWith(root + sep))
    throw Error("项目不能包含临时会话目录");
  const model = env.ASSISTANT_MODEL?.trim();
  if (
    !model ||
    /[\p{Cc}\p{Cf}]/u.test(model) ||
    !URL.canParse(env.ASSISTANT_BASE_URL)
  )
    throw Error("请配置 ASSISTANT_MODEL 和 ASSISTANT_BASE_URL");
  const url = new URL(env.ASSISTANT_BASE_URL);
  if (
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    !(
      url.protocol === "https:" ||
      (url.protocol === "http:" && url.hostname === "127.0.0.1")
    )
  )
    throw Error("请使用 HTTPS 或本机回环模型地址");
  return {
    root,
    host,
    profile: {
      model,
      url: url.href.replace(/\/+$/, ""),
      key: env.ASSISTANT_API_KEY,
    },
  };
}

function visible(text) {
  return String(text).replace(/[\p{Cc}\p{Cf}]/gu, (c) =>
    c === "\n" ? c : "\\u{" + c.codePointAt(0).toString(16) + "}",
  );
}

export async function serveProject(
  options,
  terminal,
  show,
  encode = (link) => QRCode.toString(link, { type: "terminal", small: true }),
) {
  let asking = false;
  const session = new AbortController();
  terminal.once("close", () => session.abort());
  terminal.once("SIGINT", () => terminal.close());
  async function approve(title, details) {
    if (asking || session.signal.aborted) return false;
    asking = true;
    const token = String(randomInt(100000, 1000000));
    try {
      show(visible([title, options.root, details].join("\n")));
      const response = await terminal.question(
        "输入 " + token + " 确认，其他输入拒绝 > ",
        {
          signal: AbortSignal.any([session.signal, AbortSignal.timeout(90000)]),
        },
      );
      return !session.signal.aborted && response === token;
    } catch {
      return false;
    } finally {
      asking = false;
    }
  }
  const home = await mkdtemp(join(tmpdir(), "assistant-server-"));
  // Let any cancelled DSH child finish before removing its private history.
  process.once("beforeExit", async () => {
    try {
      await rm(home, { recursive: true, force: true });
    } catch {
      show("临时会话清理失败，请核对 " + visible(home));
    }
  });
  let server;
  const listHeld = () => {
    const jobs = server.snapshot().deferred;
    show(
      jobs.length
        ? visible(
            jobs
              .map(
                (job, i) =>
                  `${i + 1}. ${job.started ? "已启动，可能已改动文件" : "原排队任务"} · ${job.text.slice(0, 80)}`,
              )
              .join("\n"),
          )
        : "没有待恢复任务",
    );
  };
  let announced = false,
    warned = false;
  server = await startRemote({
    ...options,
    home,
    changed: () => {
      if (!options.recovery || !server || session.signal.aborted) return;
      const state = server.snapshot();
      if (state.recoveryError && !warned)
        show(
          "恢复记录保存失败，请检查磁盘权限、空间及待恢复数量，重启前核对已执行的改动。",
        );
      warned = Boolean(state.recoveryError);
      if (announced || !state.device) return;
      announced = true;
      listHeld();
    },
    encode,
    approve: (device) =>
      approve(
        "允许设备查看项目、提交开发任务和审批写入？项目内容可能发送至模型。",
        device,
      ),
    approveTest: (detail) => approve("运行测试并返回日志？", detail),
    approveBuild: (detail) => approve("运行构建并返回日志和产物摘要？", detail),
    onComplete: (_, status) => show(visible(status)),
  }).catch((error) => {
    options.recovery?.close();
    throw error;
  });
  if (session.signal.aborted) {
    server.close({ preserve: true });
    options.recovery?.close();
    throw Error("终端已关闭");
  }
  const state = server.snapshot();
  const expiry = setTimeout(
    () => {
      if (!server.snapshot().device) terminal.close();
    },
    Math.max(0, state.expires - Date.now()),
  );
  session.signal.addEventListener(
    "abort",
    () => {
      clearTimeout(expiry);
      server.close({ preserve: true });
      options.recovery?.close();
    },
    { once: true },
  );
  show(
    "项目 " +
      visible(options.root) +
      "\n模型 " +
      visible(options.profile.model) +
      "\n临时会话目录 " +
      visible(home) +
      "\n" +
      state.origin +
      "\n" +
      state.fingerprint,
  );
  show(state.qr);
  show("使用手机扫码，五分钟内有效。Ctrl+C 断开连接并停止服务。");
  if (options.recovery) {
    show(
      "已启用加密恢复。配对后输入 list 查看、resume 序号 重新执行、discard 序号 丢弃。",
    );
    terminal.on("line", async (line) => {
      if (asking || session.signal.aborted) return;
      const view = server.snapshot();
      if (!view.device) return show("请先重新配对");
      if (line.trim() === "list") return listHeld();
      const match = /^(resume|discard)\s+([1-9]\d*)$/.exec(line.trim());
      const job = match && view.deferred[Number(match[2]) - 1];
      if (!job) return show("输入 list 查看待恢复任务");
      const discard = match[1] === "discard";
      if (!discard && view.running) return show("请等待当前任务结束");
      if (
        !(await approve(
          discard
            ? "丢弃这条恢复记录？已执行的改动会保留。"
            : "从头执行此任务？请先核对项目中已有的改动。",
          job.text,
        ))
      )
        return;
      try {
        server.recover(job.taskId, discard);
        listHeld();
      } catch (error) {
        show(visible(error.message));
      }
    });
  }
  return server;
}

if (import.meta.main) {
  const [directory, host] = process.argv.slice(2);
  if (!directory || !host) {
    console.log(
      "用法  node desktop/project-server.mjs <项目目录> <本机内网地址>",
    );
    console.log(addresses().join("\n") || "没有可用的内网地址");
    process.exitCode = 1;
  } else if (!process.stdin.isTTY || !process.stdout.isTTY) {
    console.error("仅支持交互终端");
    process.exitCode = 1;
  } else {
    let terminal, recovery;
    try {
      const options = await serverOptions(directory, host);
      if (process.env.ASSISTANT_RECOVERY_KEY !== undefined) {
        const encoded = process.env.ASSISTANT_RECOVERY_KEY;
        delete process.env.ASSISTANT_RECOVERY_KEY;
        recovery = serverRecovery(options.root, encoded);
        options.recovery = recovery;
      }
      terminal = createInterface({
        input: process.stdin,
        output: process.stdout,
      });
      await serveProject(options, terminal, console.log);
    } catch (error) {
      terminal?.close();
      recovery?.close();
      console.error(visible(error.message));
      process.exitCode = 1;
    }
  }
}
