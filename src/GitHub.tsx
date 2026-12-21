import { tr, locale } from "./i18n";
import { useState } from "react";
import {
  GitBranch,
  GitPullRequest,
  CircleDot,
  RefreshCw,
  MessageSquare,
  Plus,
  Bell,
  BellOff,
  Rocket,
  Activity,
} from "lucide-react";
import { call } from "./api";

type Summary = { number: number; title: string; author: string };
type Run = {
  id: number;
  name: string;
  state: string;
  branch: string;
  sha: string;
  url: string;
  updated: string;
  watching: boolean;
  completed: boolean;
};
type Site = { sha: string; branch: string; url: string; public: boolean };
type Repository = {
  repo: string;
  base: string;
  limits: string[];
  branches: { name: string; sha: string }[];
  issues: (Summary & { body: string })[];
  pulls: (Summary & {
    head: string;
    base: string;
    draft: boolean;
    sha: string;
  })[];
};
type Diff = {
  number: number;
  sha: string;
  baseSha: string;
  total: number;
  files: {
    name: string;
    status: string;
    patch: string;
    partial: boolean;
    additions: number;
    deletions: number;
  }[];
};
type Mode = "issue" | "branch" | "pull" | "comment";
const labels = {
  issue: "创建 Issue",
  branch: "创建远端分支",
  pull: "创建草稿 PR",
  comment: "提交审查意见",
};
export function GitHub() {
  const [repo, setRepo] = useState<Repository>();
  const [diff, setDiff] = useState<Diff>();
  const [runs, setRuns] = useState<Run[]>();
  const [site, setSite] = useState<Site>();
  const [mode, select] = useState<Mode>("issue");
  const [busy, wait] = useState(false);
  const [message, notify] = useState("");
  const [drafts, setDrafts] = useState<
    Record<string, { title: string; body: string }>
  >({});
  const draftKey =
    mode === "comment" ? `comment:${diff?.number}:${diff?.sha}` : mode;
  const { title, body } = drafts[draftKey] ?? { title: "", body: "" };
  const changeDraft = (title: string, body: string) =>
    setDrafts((d) => ({ ...d, [draftKey]: { title, body } }));
  const [uncertain, setUncertain] = useState(false);
  const [name, setName] = useState("codex/");
  const [source, setSource] = useState("");
  const [target, setTarget] = useState("");
  const base = mode === "branch" ? source : target;
  const [head, setHead] = useState("");
  const run = async (task: () => Promise<void>) => {
    if (busy) return;
    wait(true);
    notify("");
    try {
      await task();
    } catch (e) {
      const error = e instanceof Error ? e.message : tr("操作失败");
      if (error.includes("写入结果不确定")) setUncertain(true);
      notify(error);
    } finally {
      wait(false);
    }
  };
  const read = async () => {
    const data = await call<Repository>("remoteGithub", { op: "list" });
    setRepo(data);
    setSite(undefined);
    setRuns(undefined);
    setUncertain(false);
    setDiff(undefined);
    const keep = (value: string) =>
      data.branches.some((b) => b.name === value) ? value : "";
    setSource(repo ? keep(source) : keep(data.base));
    setTarget(repo ? keep(target) : keep(data.base));
    setHead(keep(head));
    if (mode === "comment") select("pull");
  };
  const loadRuns = async () => {
    const result = await call<{ runs: Run[] }>("remoteGithub", {
      op: "runs",
      repo: repo?.repo,
    });
    setRuns(result.runs);
  };
  const monitor = (r: Run) =>
    run(async () => {
      await call("remoteGithub", {
        op: "watch",
        repo: repo?.repo,
        runId: r.id,
        enabled: !r.watching,
      });
      await loadRuns();
    });
  const preview = () =>
    run(async () => {
      setSite(undefined);
      setSite(
        await call<Site>("remoteGithub", { op: "site", repo: repo?.repo }),
      );
    });
  const deploy = () =>
    run(async () => {
      const result = await call<{ url: string }>("remoteGithub", {
        ...site,
        op: "deploy",
        repo: repo?.repo,
        id: crypto.randomUUID(),
      });
      setSite(undefined);
      notify(tr("已提交发布任务 ·") + " " + result.url);
      setRuns(undefined);
    });
  const review = (p: Repository["pulls"][number]) =>
    run(async () => {
      const d = await call<Diff>("remoteGithub", {
        op: "diff",
        repo: repo?.repo,
        number: p.number,
        sha: p.sha,
      });
      setDiff(d);
      select("comment");
    });
  const submit = () =>
    run(async () => {
      if (!repo) return;
      const ref = (s: string) => repo.branches.find((b) => b.name === s)?.sha;
      const input =
        mode === "comment"
          ? {
              number: diff?.number,
              sha: diff?.sha,
              baseSha: diff?.baseSha,
              body,
            }
          : mode === "branch"
            ? { name, base, baseSha: ref(base) }
            : mode === "pull"
              ? { head, base, sha: ref(head), baseSha: ref(base), title, body }
              : { title, body };
      const receipt = await call<{ action: string; url: string }>(
        "remoteGithub",
        { ...input, id: crypto.randomUUID(), repo: repo.repo, op: mode },
      );
      changeDraft("", "");
      if (mode === "branch") setName("codex/");
      const done = receipt.action + " " + tr("成功 ·") + " " + receipt.url;
      try {
        await read();
        notify(done);
      } catch {
        notify(done + " " + tr("· 刷新失败"));
      }
    });
  const branches = repo?.branches.map((b) => (
    <option key={b.name} value={b.name}>
      {b.name}
    </option>
  ));
  return (
    <section className="github-work">
      <div className="line wrap">
        <h3 className="grow">{repo?.repo ?? "GitHub"}</h3>
        <button disabled={busy} onClick={() => run(read)}>
          <RefreshCw />
          {busy ? tr("处理中") : repo ? tr("刷新") : tr("读取 GitHub")}
        </button>
      </div>
      {repo && (
        <>
          {repo.limits.map((limit) => (
            <p key={limit}>{limit}</p>
          ))}
          <div className="line wrap">
            <button disabled={busy} onClick={() => run(loadRuns)}>
              <Activity />
              {runs ? tr("刷新运行") : tr("查看运行")}
            </button>
            <button disabled={busy || uncertain} onClick={preview}>
              <Rocket />
              {tr("预览网站发布")}
            </button>
          </div>
          {site && (
            <div>
              <p className="prose-text">
                {site.url} ·{" "}
                {site.public ? tr("对外公开") : tr("按 Pages 设置")}{" "}
                {tr("· 覆盖现有网站")}
              </p>
              <p className="prose-text">
                public/ · {site.branch} · {site.sha}
              </p>
              <button disabled={busy || uncertain} onClick={deploy}>
                <Rocket />
                {tr("申请发布")}
              </button>
            </div>
          )}
          {runs && (
            <details open>
              <summary>
                {tr("最近运行 ·")} {runs.length} {tr("/ 上限 20")}
              </summary>
              {runs.map((r) => (
                <details key={r.id}>
                  <summary className="prose-text">
                    {r.name} · {r.state} {r.watching && tr("· 监控中")}
                  </summary>
                  <p className="prose-text">
                    {r.branch} · {r.sha} ·{" "}
                    {new Date(r.updated).toLocaleString(locale)}
                  </p>
                  <p className="prose-text">{r.url}</p>
                  {!r.completed && (
                    <button disabled={busy} onClick={() => monitor(r)}>
                      {r.watching ? <BellOff /> : <Bell />}
                      {r.watching ? tr("停止监控") : tr("监控至结束")}
                    </button>
                  )}
                </details>
              ))}
            </details>
          )}
          <details>
            <summary>
              {tr("开放的 Issue ·")} {repo.issues.length}
            </summary>
            {repo.issues.map((i) => (
              <details key={i.number}>
                <summary>
                  #{i.number} · {i.title} · {i.author}
                </summary>
                <pre className="prose-text">{i.body}</pre>
              </details>
            ))}
          </details>
          <details>
            <summary>
              {tr("远端分支 ·")} {repo.branches.length}
            </summary>
            {repo.branches.map((b) => (
              <p className="prose-text" key={b.name}>
                {b.name} · {b.sha.slice(0, 10)}
              </p>
            ))}
          </details>
          <details>
            <summary>
              {tr("开放的 PR ·")} {repo.pulls.length}
            </summary>
            {repo.pulls.map((p) => (
              <div key={p.number} className="line wrap">
                <p className="grow prose-text">
                  #{p.number} {p.draft ? tr("草稿") : ""} · {p.title} · {p.head}{" "}
                  → {p.base}
                </p>
                <button disabled={busy} onClick={() => review(p)}>
                  <MessageSquare />
                  {tr("查看差异")}
                </button>
              </div>
            ))}
          </details>
          <div className="line wrap">
            {(["issue", "branch", "pull"] as const).map((m) => {
              const Icon =
                m === "branch"
                  ? GitBranch
                  : m === "issue"
                    ? CircleDot
                    : GitPullRequest;
              return (
                <button
                  key={m}
                  className={m === mode ? "primary" : ""}
                  disabled={busy}
                  onClick={() => {
                    select(m);
                    notify("");
                  }}
                >
                  <Icon />
                  {tr(labels[m])}
                </button>
              );
            })}
          </div>
          <fieldset
            disabled={busy || uncertain}
            style={{
              border: 0,
              padding: 0,
              margin: 0,
              minWidth: 0,
              display: "grid",
              gap: 10,
            }}
          >
            {mode === "comment" && diff && (
              <>
                <strong>
                  PR #{diff.number} · {diff.sha.slice(0, 10)} ·{" "}
                  {diff.files.length}/{diff.total} {tr("个文件")}
                </strong>
                {diff.files.map((f) => (
                  <details key={f.name}>
                    <summary>
                      {f.name} · +{f.additions} −{f.deletions}
                    </summary>
                    <pre className="prose-text">{f.patch}</pre>
                    {f.partial && <small>{tr("文件差异不完整")}</small>}
                  </details>
                ))}
              </>
            )}
            {(mode === "pull" || mode === "branch") && (
              <div className="line wrap">
                {mode === "pull" && (
                  <select
                    aria-label={tr("来源分支")}
                    value={head}
                    onChange={(e) => setHead(e.target.value)}
                  >
                    <option value="">{tr("选择来源分支")}</option>
                    {branches}
                  </select>
                )}
                <label>
                  {mode === "pull" ? tr("合并到") : tr("基于")}{" "}
                  <select
                    aria-label={tr("基准分支")}
                    value={base}
                    onChange={(e) =>
                      (mode === "branch" ? setSource : setTarget)(
                        e.target.value,
                      )
                    }
                  >
                    <option value="">{tr("选择基准分支")}</option>
                    {branches}
                  </select>
                </label>
              </div>
            )}
            {mode === "branch" ? (
              <input
                aria-label={tr("新分支名称")}
                maxLength={120}
                value={name}
                onChange={(e) => setName(e.target.value)}
              />
            ) : (
              <>
                {mode !== "comment" && (
                  <input
                    placeholder={tr("标题")}
                    maxLength={200}
                    value={title}
                    onChange={(e) => changeDraft(e.target.value, body)}
                  />
                )}
                <textarea
                  placeholder={mode === "comment" ? tr("审查意见") : tr("说明")}
                  rows={4}
                  maxLength={4000}
                  value={body}
                  onChange={(e) => changeDraft(title, e.target.value)}
                />
              </>
            )}
            <button
              disabled={
                mode === "comment"
                  ? !body.trim()
                  : mode === "branch"
                    ? !name.trim() || name.trim().endsWith("/") || !base
                    : !title.trim() ||
                      (mode === "pull" && (!head || !base || head === base))
              }
              onClick={submit}
            >
              <Plus />
              {tr(labels[mode])}
            </button>
          </fieldset>
        </>
      )}
      {message && (
        <p role="status" className="prose-text">
          {message}
        </p>
      )}
    </section>
  );
}
