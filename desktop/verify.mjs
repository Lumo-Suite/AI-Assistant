import { spawn } from "node:child_process";
import { readFile, lstat, access, realpath, readdir } from "node:fs/promises";
import { constants } from "node:fs";
import { join, delimiter } from "node:path";
import { homedir } from "node:os";
import { stripVTControlCharacters } from "node:util";
import { samePath } from "./path.mjs";

const diagnoses = [
  [
    /ENOSPC|no space left on device/i,
    "磁盘空间不足，检查构建目录和临时目录的可用空间。",
  ],
  [
    /ERR_MODULE_NOT_FOUND|MODULE_NOT_FOUND|cannot find (?:package|module)/i,
    "依赖或模块路径不可用，检查清单、锁文件和报错中的引用路径。",
  ],
  [
    /AssertionError|ERR_ASSERTION|expected .* (?:to be|but got)/i,
    "断言失败，对照失败用例的实际值与预期值。",
  ],
  [
    /error TS\d+|SyntaxError|Compilation failed|\.dart:\d+:\d+: Error:/i,
    "编译未通过，先修复报错文件中标明的行列。",
  ],
  [
    /no profiles for|code signing|requires a development team/i,
    "请在 Xcode 核对开发团队、签名和描述文件。",
  ],
  [
    /unable to locate a java runtime|JAVA_HOME is not set|JAVA_HOME is set to an invalid directory/i,
    "检查 Mac 上的 JDK 安装及 JAVA_HOME。",
  ],
  [
    /EADDRINUSE|address already in use/i,
    "端口被占用，请核对本机服务和测试配置。",
  ],
  [
    /ETIMEDOUT|ECONNREFUSED|ENOTFOUND/i,
    "网络连接失败，请核对目标主机和服务可用性。",
  ],
];
export function diagnose(output) {
  const lines = output.split(/\r?\n/);
  for (const [pattern, hint] of diagnoses) {
    const line = lines.find((s) => pattern.test(s));
    if (line)
      return "排查建议 · " + hint + "\n日志依据 · " + line.trim().slice(0, 240);
  }
  return "";
}

export async function manifest(root, script = "test") {
  const file = join(root, "package.json");
  const stat = await lstat(file).catch(() => null);
  if (
    !stat?.isFile() ||
    stat.size > 1024 * 1024 ||
    !samePath(await realpath(file), file)
  )
    throw Error("项目根目录缺少可用的 package.json");
  const raw = await readFile(file, "utf8");
  const { scripts, packageManager } = JSON.parse(raw);
  if (typeof scripts?.[script] !== "string" || !scripts[script].trim())
    throw Error("项目没有 " + script + " 脚本");
  const name = packageManager?.split("@")[0];
  const files = await readdir(root);
  const manager =
    name ||
    (files.includes("pnpm-lock.yaml")
      ? "pnpm"
      : files.includes("yarn.lock")
        ? "yarn"
        : "npm");
  if (!["npm", "pnpm", "yarn"].includes(manager))
    throw Error("当前支持 npm、pnpm 和 yarn 项目");
  const commands = ["pre" + script, script, "post" + script]
    .filter((k) => scripts[k])
    .map((k) => k + " · " + scripts[k]);
  return { raw, manager, commands };
}

export async function managerPath(manager) {
  const versions = join(homedir(), ".nvm", "versions", "node");
  const nvm = await readdir(versions).catch(() => []);
  const roots = [
    ...(process.env.PATH || "").split(delimiter),
    "/opt/homebrew/bin",
    "/usr/local/bin",
    ...nvm
      .sort((a, b) => b.localeCompare(a, "en", { numeric: true }))
      .map((v) => join(versions, v, "bin")),
  ];
  for (const path of roots) {
    const file = join(
      path,
      process.platform === "win32" ? `${manager}.cmd` : manager,
    );
    if (
      await access(file, constants.X_OK).then(
        () => true,
        () => false,
      )
    )
      return { file, path: [path, ...roots].join(delimiter) };
  }
  throw Error("未找到 " + manager);
}

export async function verifyProject({
  root,
  signal,
  approve,
  timeout = 120000,
}) {
  const { raw, manager, commands } = await manifest(root);
  const { file, path } = await managerPath(manager);
  signal.throwIfAborted();
  if (
    !(await approve(root + "\n" + file + " run test\n" + commands.join("\n")))
  )
    throw Error("Mac 已拒绝执行测试");
  signal.throwIfAborted();
  if ((await manifest(root)).raw !== raw) throw Error("脚本已变化，请重新确认");
  signal.throwIfAborted();
  return runApproved({
    root,
    file,
    path,
    signal,
    timeout,
    args: ["run", "test"],
    label: "测试",
  });
}

export async function runApproved({
  root,
  file,
  path,
  signal,
  timeout,
  args,
  label,
  env = {},
}) {
  signal.throwIfAborted();
  return new Promise((resolve, reject) => {
    const child = spawn(file, args, {
      cwd: root,
      detached: true,
      shell: process.platform === "win32",
      stdio: ["ignore", "pipe", "pipe"],
      env: {
        ...env,
        PATH: path,
        HOME: homedir(),
        TMPDIR: process.env.TMPDIR,
        LANG: process.env.LANG || "en_US.UTF-8",
        CI: "true",
        NO_COLOR: "1",
      },
    });
    let tail = "",
      timedOut = false;
    const capture = (data) => {
      tail = (tail + data).slice(-6000);
    };
    child.stdout.setEncoding("utf8").on("data", capture);
    child.stderr.setEncoding("utf8").on("data", capture);
    const stop = () => {
      if (child.pid)
        try {
          process.kill(-child.pid, "SIGKILL");
        } catch {}
    };
    const timer = setTimeout(() => {
      timedOut = true;
      stop();
    }, timeout);
    signal.addEventListener("abort", stop, { once: true });
    child.once("error", (e) => {
      clearTimeout(timer);
      signal.removeEventListener("abort", stop);
      reject(e);
    });
    child.once("close", (code) => {
      clearTimeout(timer);
      signal.removeEventListener("abort", stop);
      if (signal.aborted) return reject(signal.reason);
      if (timedOut) return reject(Error(label + "超时"));
      resolve({
        ok: code === 0,
        output:
          (code === 0 ? label + "通过" : label + "失败 · " + code) +
          "\n" +
          stripVTControlCharacters(tail),
      });
    });
  });
}
