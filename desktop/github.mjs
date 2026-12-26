import { execFile } from "node:child_process";
import { access, realpath } from "node:fs/promises";
import { promisify } from "node:util";
import { homedir } from "node:os";
import { createHash } from "node:crypto";
import { actionMonitor } from "./actions.mjs";
import { samePath } from "./path.mjs";

const execute = promisify(execFile);
const trim = (v, n) => (typeof v === "string" ? v.slice(0, n) : "");
const sha = (v) => typeof v === "string" && /^[a-f0-9]{40}$/.test(v);
const invalid = () => {
  throw Error("请核对 GitHub 操作和参数");
};
function field(value, max) {
  if (
    typeof value !== "string" ||
    !value.trim() ||
    value.length > max ||
    /[\x00-\x08\x0b-\x1f\u202a-\u202e\u2066-\u2069]/.test(value)
  )
    invalid();
  return value.trim();
}

export async function githubRepository(root) {
  if (!root || !samePath(await realpath(root), root))
    throw Error("请选择 GitHub 项目根目录");
  const gitBinary = process.platform === "win32" ? "git.exe" : "git";
  const git = async (args) => {
    try {
      const { stdout } = await execute(gitBinary, ["-C", root, ...args], {
        timeout: 5000,
        maxBuffer: 16384,
        env: {
          HOME: homedir(),
          PATH: process.env.PATH,
          GIT_TERMINAL_PROMPT: "0",
        },
      });
      return stdout.trim();
    } catch {
      throw Error("项目未配置 GitHub origin");
    }
  };
  if ((await git(["rev-parse", "--show-toplevel"])) !== root)
    throw Error("请选择 Git 仓库根目录");
  const remote = await git([
    "config",
    "--local",
    "--get-all",
    "remote.origin.url",
  ]);
  const match =
    /^(?:git@github\.com:|https:\/\/github\.com\/|ssh:\/\/git@github\.com\/)([a-z0-9][a-z0-9-]{0,38})\/([a-z0-9_.-]{1,104}?)\/?$/i.exec(
      remote,
    );
  if (!match) throw Error("仅支持单个 github.com origin");
  const repo = match[2].replace(/\.git$/i, "");
  if (!repo || repo === "." || repo === ".." || repo.length > 100) invalid();
  return match[1] + "/" + repo;
}

// Keep GitHub authentication inside the local CLI. Send payloads via stdin.
async function githubApi(endpoint, body, signal) {
  let cli = process.platform === "win32" ? "gh.exe" : undefined;
  for (const path of [
    "/opt/homebrew/bin/gh",
    "/usr/local/bin/gh",
    "/usr/bin/gh",
  ]) {
    if (
      await access(path).then(
        () => true,
        () => false,
      )
    ) {
      cli = path;
      break;
    }
  }
  if (!cli) throw Error("请安装并登录 GitHub CLI");
  const args = ["api", "--hostname", "github.com", endpoint];
  if (endpoint.endsWith("/dispatches"))
    args.push("-H", "X-GitHub-Api-Version: 2026-03-10");
  if (body) args.push("--method", "POST", "--input", "-");
  try {
    const request = execute(cli, args, {
      cwd: homedir(),
      timeout: 30000,
      maxBuffer: 10 * 1024 * 1024,
      signal,
      env: {
        ...process.env,
        GH_PROMPT_DISABLED: "1",
        GH_NO_UPDATE_NOTIFIER: "1",
      },
    });
    request.child.stdin.on("error", () => {});
    request.child.stdin.end(body ? JSON.stringify(body) : undefined);
    return JSON.parse((await request).stdout);
  } catch {
    throw Error(
      body
        ? "写入结果不确定，请刷新 GitHub 核实后再操作"
        : "GitHub 读取失败，请检查网络、CLI 登录与仓库权限",
    );
  }
}

const labels = {
  deploy: "提交发布任务",
  issue: "创建 Issue",
  branch: "创建远端分支",
  pull: "创建草稿 PR",
  comment: "提交审查意见",
};
function branch(value) {
  const s = field(value, 120);
  if (
    !/^[a-zA-Z0-9][a-zA-Z0-9_./-]*$/.test(s) ||
    s
      .split("/")
      .some(
        (part) =>
          !part ||
          part.startsWith(".") ||
          part.endsWith(".lock") ||
          part.endsWith(".") ||
          part.includes(".."),
      )
  )
    invalid();
  return s;
}

export function githubWorkspace({
  root,
  approve,
  api = githubApi,
  notify,
  delay,
}) {
  const actions = actionMonitor({ notify, delay });
  const resolve = () => githubRepository(root);
  const seen = new Map();
  let shared;
  let active = false;
  async function perform(data, phone, signal) {
    const repo = await resolve();
    const { op } = data;
    const base = "repos/" + repo;
    const read = (path) => api(base + path, undefined, signal);
    async function check() {
      signal.throwIfAborted();
      if ((await resolve()) !== repo)
        throw Error("项目 origin 已变化，请重新打开");
    }
    if (phone && shared !== repo) {
      if (
        op !== "list" ||
        !(await approve(
          "向配对设备共享 GitHub 项目资料？",
          repo +
            "\n允许本次连接读取分支、Issue、PR、文件差异、Actions 运行和网站发布配置。",
        ))
      )
        throw Error("Mac 未允许共享项目资料");
      await check();
      shared = repo;
    }
    if (op !== "list" && data.repo !== repo) throw Error("仓库已变化，请刷新");
    const context = { repo, read, check, signal };
    if (op === "runs") return actions.list(context);
    if (op === "watch")
      return actions.follow(context, data.runId, data.enabled);
    if (op === "site") return actions.preview(context);
    if (op === "deploy")
      return actions.deploy(context, data, approve, (path, body) =>
        api(base + path, body, signal),
      );
    if (op === "list") {
      const meta = await read("");
      if (meta.full_name?.toLowerCase() !== repo.toLowerCase())
        throw Error("仓库地址已变化，请更新 origin");
      const refs = await read("/branches?per_page=100");
      const issues = await read("/issues?state=open&per_page=50");
      const pulls = await read("/pulls?state=open&per_page=30");
      const limits = [];
      if (refs.length === 100) {
        limits.push("分支仅取前 100 项及默认分支");
        if (!refs.some((r) => r.name === meta.default_branch))
          refs.unshift(
            await read("/branches/" + encodeURIComponent(meta.default_branch)),
          );
      }
      if (issues.length === 50)
        limits.push("Issue 从前 50 条开放记录中筛选（含 PR）");
      if (pulls.length === 30) limits.push("PR 仅取前 30 项");
      await check();
      const summary = (v) => ({
        number: v.number,
        title: trim(v.title, 250),
        author: trim(v.user?.login, 60),
      });
      return {
        repo,
        base: meta.default_branch,
        limits,
        branches: refs.map((r) => ({ name: r.name, sha: r.commit.sha })),
        issues: issues
          .filter((v) => !v.pull_request)
          .map((v) => ({
            ...summary(v),
            body:
              trim(v.body, 3000) +
              (v.body?.length > 3000 ? "\n…正文已截断" : ""),
          })),
        pulls: pulls.map((p) => ({
          ...summary(p),
          draft: p.draft,
          head: p.head.ref,
          base: p.base.ref,
          sha: p.head.sha,
        })),
      };
    }
    const number = data.number;
    if (
      ["diff", "comment"].includes(op) &&
      (!Number.isSafeInteger(number) || number < 1 || !sha(data.sha))
    )
      invalid();
    const current = async () => {
      const pr = await read("/pulls/" + number);
      if (pr.state !== "open" || pr.head.sha !== data.sha)
        throw Error("PR 已变化，请刷新并重新审阅");
      return pr;
    };
    if (op === "diff") {
      const pr = await current();
      const files = await read("/pulls/" + number + "/files?per_page=100");
      const latest = await current();
      if (pr.base.sha !== latest.base.sha)
        throw Error("目标分支已更新，请刷新");
      await check();
      let left = 200000;
      return {
        repo,
        number,
        sha: pr.head.sha,
        baseSha: pr.base.sha,
        total: pr.changed_files,
        files: files.map((f) => {
          const patch = trim(f.patch, Math.min(30000, left));
          left -= patch.length;
          return {
            name: f.filename,
            status: f.status,
            additions: f.additions,
            deletions: f.deletions,
            patch,
            partial: !f.patch || patch.length !== f.patch.length,
          };
        }),
      };
    }
    if (!Object.hasOwn(labels, op)) invalid();
    const readBranch = async (name) => {
      const ref = await read("/branches/" + encodeURIComponent(branch(name)));
      if (ref.name !== name || !sha(ref.commit.sha)) throw Error("分支不可用");
      return ref.commit.sha;
    };
    const plan = async () => {
      if (op === "comment") {
        const pr = await current();
        if (pr.base.sha !== data.baseSha)
          throw Error("目标分支已更新，请重新审阅");
        return [
          "/pulls/" + number + "/reviews",
          {
            event: "COMMENT",
            body: field(data.body, 4000),
            commit_id: data.sha,
          },
          "PR #" + number + " · " + pr.title + "\n" + data.sha,
        ];
      }
      if (op === "branch") {
        const name = branch(data.name);
        const source = await readBranch(data.base);
        if (source !== data.baseSha) throw Error("分支已更新，请刷新");
        return [
          "/git/refs",
          { ref: "refs/heads/" + name, sha: source },
          data.base + " → " + name + "\n" + source,
        ];
      }
      const title = field(data.title, 200);
      if (/[\r\n]/.test(title)) invalid();
      const body = data.body ? field(data.body, 4000) : "";
      if (op === "issue") return ["/issues", { title, body }, title];
      if (data.head === data.base) throw Error("请选择不同的来源和目标分支");
      const head = await readBranch(data.head);
      const base = await readBranch(data.base);
      if (head !== data.sha || base !== data.baseSha)
        throw Error("分支已更新，请刷新");
      return [
        "/pulls",
        { title, body, head: data.head, base: data.base, draft: true },
        data.head + " → " + data.base + "\n" + head + "\n" + title,
      ];
    };
    const [path, payload, details] = await plan();
    if (
      !(await approve(
        labels[op] + "？",
        [repo, details, payload.body].filter(Boolean).join("\n\n"),
      ))
    )
      throw Error("Mac 未批准本次操作");
    await check();
    if (op !== "issue") await plan();
    await check();
    const result = await api(base + path, payload, signal);
    return {
      repo,
      done: true,
      action: labels[op],
      number: result.number ?? number ?? null,
      url:
        op === "branch"
          ? "https://github.com/" + repo + "/tree/" + data.name
          : trim(result.html_url, 2048),
    };
  }
  return async (data, { phone = false, signal } = {}) => {
    if (!signal || !data || typeof data.op !== "string") invalid();
    signal.throwIfAborted();
    if (active) throw Error("请等待上次 GitHub 操作完成");
    const write = Object.hasOwn(labels, data.op);
    const id = data.id;
    let hash;
    if (write) {
      if (typeof id !== "string" || !/^[a-f0-9-]{36}$/i.test(id)) invalid();
      hash = createHash("sha256").update(JSON.stringify(data)).digest("hex");
      if (seen.has(id)) {
        const previous = seen.get(id);
        if (previous.hash !== hash) throw Error("请求编号已使用");
        return previous.task;
      }
    }
    active = true;
    try {
      const task = perform(data, phone, signal);
      if (write) seen.set(id, { hash, task });
      return await task;
    } finally {
      active = false;
    }
  };
}
