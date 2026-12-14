import { spawn } from "node:child_process";
import { readFile, lstat, access, realpath, readdir } from "node:fs/promises";
import { constants } from "node:fs";
import { join, delimiter } from "node:path";
import { homedir } from "node:os";
import { stripVTControlCharacters } from "node:util";

async function manifest(root) {
  const file = join(root, "package.json");
  const stat = await lstat(file).catch(() => null);
  if (
    !stat?.isFile() ||
    stat.size > 1024 * 1024 ||
    (await realpath(file)) !== file
  )
    throw Error("项目根目录缺少可用的 package.json");
  const raw = await readFile(file, "utf8");
  const { scripts, packageManager } = JSON.parse(raw);
  if (typeof scripts?.test !== "string" || !scripts.test.trim())
    throw Error("项目没有 test 脚本");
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
  const commands = ["pretest", "test", "posttest"]
    .filter((k) => scripts[k])
    .map((k) => k + " · " + scripts[k]);
  return { raw, manager, commands };
}

async function managerPath(manager) {
  const versions = join(homedir(), ".nvm", "versions", "node");
  const nvm = await readdir(versions).catch(() => []);
  const roots = [
    ...(process.env.PATH || "").split(delimiter),
    "/opt/homebrew/bin",
    "/usr/local/bin",
    ...nvm
      .sort((a, b) => b.localeCompare(a, "en", { numeric: true }))
      .map((v) => join(versions, v, "bin")),
  ].filter((p) => p.startsWith("/"));
  for (const path of roots) {
    const file = join(path, manager);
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
  return new Promise((resolve, reject) => {
    const child = spawn(file, ["run", "test"], {
      cwd: root,
      detached: true,
      stdio: ["ignore", "pipe", "pipe"],
      env: {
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
    child.once("error", reject);
    child.once("close", (code) => {
      clearTimeout(timer);
      signal.removeEventListener("abort", stop);
      if (signal.aborted) return reject(signal.reason);
      if (timedOut) return reject(Error("测试超时"));
      resolve({
        ok: code === 0,
        output:
          (code === 0 ? "测试通过" : "测试失败 · " + code) +
          "\n" +
          stripVTControlCharacters(tail),
      });
    });
  });
}
