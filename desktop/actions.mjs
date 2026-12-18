import { readFileSync } from "node:fs";

const workflow = "assistant-pages.yml";
const template = readFileSync(
  new URL(workflow, import.meta.url),
  "utf8",
).trim();
const validId = (id) => Number.isSafeInteger(id) && id > 0;
const path = "/actions/runs/";
const revision = /^[0-9a-f]{40}$/;
const describe = (repo, run) => ({
  id: run.id,
  name: String(run.name || run.path || "Actions").slice(0, 150),
  state: run.conclusion || run.status,
  completed: run.status === "completed",
  branch: run.head_branch,
  sha: run.head_sha,
  updated: run.updated_at,
  url: "https://github.com/" + repo + path + run.id,
});

export function actionMonitor({ notify, delay = 30000 }) {
  const watches = new Map();
  function watch({ id, repo, read, check, signal }) {
    if (!validId(id)) throw Error("请核对运行编号");
    if (watches.has(id)) return;
    let timer,
      failures = 0;
    const stop = () => {
      clearTimeout(timer);
      signal.removeEventListener("abort", stop);
      watches.delete(id);
    };
    const poll = async () => {
      try {
        await check();
        const run = await read(path + id);
        await check();
        if (signal.aborted || watches.get(id) !== stop) return;
        if (
          run.id !== id ||
          run.repository?.full_name?.toLowerCase() !== repo.toLowerCase()
        )
          throw Error("仓库已变化");
        failures = 0;
        if (run.status === "completed") {
          stop();
          notify?.(
            "GitHub #" +
              id +
              (run.conclusion === "success"
                ? " 运行成功"
                : " 运行未成功 · " + run.conclusion),
          );
          return;
        }
      } catch {
        if (signal.aborted || watches.get(id) !== stop) return;
        if (++failures >= 3) {
          stop();
          notify?.("GitHub #" + id + " 监控中断，请核对运行结果");
          return;
        }
      }
      timer = setTimeout(poll, delay);
      timer.unref();
    };
    if (signal.aborted) return;
    watches.set(id, stop);
    signal.addEventListener("abort", stop, { once: true });
    timer = setTimeout(poll, delay);
    timer.unref();
  }
  return {
    async list({ repo, read, check }) {
      const { workflow_runs } = await read("/actions/runs?per_page=20");
      await check();
      return {
        runs: workflow_runs.map((r) => ({
          ...describe(repo, r),
          watching: watches.has(r.id),
        })),
      };
    },
    async follow(context, id, enabled) {
      if (!validId(id)) throw Error("请核对运行编号");
      if (enabled === false) {
        watches.get(id)?.();
        return { watching: false };
      }
      const run = await context.read(path + id);
      await context.check();
      if (run.id !== id || run.status === "completed")
        throw Error("请刷新运行状态");
      if (watches.size >= 8) throw Error("仅支持同时监控 8 项运行");
      watch({ ...context, id });
      return { watching: true };
    },
    async preview({ read, check, repo }) {
      if (watches.size >= 8) throw Error("仅支持同时监控 8 项运行");
      const meta = await read("");
      if (meta.full_name?.toLowerCase() !== repo.toLowerCase())
        throw Error("仓库已变化");
      const branch = meta.default_branch;
      const ref = await read("/branches/" + encodeURIComponent(branch));
      const sha = ref.commit.sha;
      if (!revision.test(sha) || ref.name !== branch) throw Error("分支不可用");
      const config = await read("/pages");
      if (
        config.build_type !== "workflow" ||
        !/^https?:\/\/[^\s]+$/.test(config.html_url)
      )
        throw Error("请先在 GitHub Pages 配置 Actions 发布");
      const file = await read(
        "/contents/.github/workflows/" + workflow + "?ref=" + sha,
      );
      if (
        file.type !== "file" ||
        file.encoding !== "base64" ||
        Buffer.from(file.content, "base64").toString().trim() !== template
      )
        throw Error("请核对 GitHub Pages 工作流模板");
      const index = await read("/contents/public/index.html?ref=" + sha);
      if (index.type !== "file" || !index.size) throw Error("请检查网站首页");
      await check();
      return { branch, sha, url: config.html_url, public: config.public };
    },
    async deploy(context, data, approve, write) {
      const verify = async () => {
        const current = await this.preview(context);
        if (
          ["branch", "url", "sha", "public"].some(
            (key) => current[key] !== data[key],
          )
        )
          throw Error("目标网站或分支已更新，请重新预览");
        return current;
      };
      const site = await verify();
      if (
        !(await approve(
          "发布网站并覆盖现有内容？",
          [
            context.repo,
            site.url,
            site.public ? "对外公开" : "可见性以 Pages 设置为准",
            site.branch,
            site.sha,
            "目录 public/ · " + workflow,
            "提交后无法从助理撤销",
          ].join("\n"),
        ))
      )
        throw Error("Mac 未批准本次操作");
      await verify();
      const result = await write(
        "/actions/workflows/" + workflow + "/dispatches",
        { ref: site.branch, inputs: { revision: site.sha } },
      );
      const id = result?.workflow_run_id;
      if (!validId(id))
        throw Error("写入结果不确定，请刷新 GitHub 核实后再操作");
      watch({ ...context, id });
      return {
        id,
        url: "https://github.com/" + context.repo + path + id,
        action: "提交发布任务",
      };
    },
  };
}
