import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, realpathSync, rmSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { setTimeout as sleep } from "node:timers/promises";
import { githubWorkspace, githubRepository } from "../desktop/github.mjs";

const repo = "demo/project",
  baseSha = "1".repeat(40),
  sha = "2".repeat(40);
function fixture(t) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "assistant-github-")));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const git = (...args) => execFileSync("git", ["-C", root, ...args]);
  git("init", "-q");
  git("remote", "add", "origin", "git@github.com:" + repo + ".git");
  const controls = {
    head: sha,
    accept: () => true,
    notifications: [],
    template: readFileSync(
      new URL("../desktop/assistant-pages.yml", import.meta.url),
      "base64",
    ),
  };
  const run = {
    id: 42,
    name: "Pages",
    head_sha: baseSha,
    repository: { full_name: repo },
    status: "in_progress",
  };
  const writes = [],
    reads = [],
    approvals = [];
  const session = githubWorkspace({
    root,
    notify: (value) => controls.notifications.push(value),
    delay: 10,
    approve: async (title, details) => {
      approvals.push([title, details]);
      return controls.accept(title);
    },
    api: async (path, body) => {
      assert.ok(path.startsWith("repos/" + repo));
      const url = path.slice(("repos/" + repo).length);
      if (body) {
        writes.push({ url, body });
        if (url === "/actions/workflows/assistant-pages.yml/dispatches")
          return { workflow_run_id: 42 };
        return {
          number: 8,
          html_url: "https://github.com/" + repo + "/issues/8",
        };
      }
      reads.push(url);
      if (url === "/pages")
        return {
          build_type: "workflow",
          html_url: "https://demo.github.io/project",
          public: true,
        };
      if (
        url.startsWith("/contents/.github/workflows/assistant-pages.yml?ref=")
      )
        return { type: "file", encoding: "base64", content: controls.template };
      if (url.startsWith("/contents/public/index.html?ref="))
        return { type: "file", size: 500 };
      if (url === "/actions/runs?per_page=20") return { workflow_runs: [run] };
      if (url === "/actions/runs/42") {
        if (controls.offline) throw Error("offline");
        return controls.conclusion
          ? { ...run, status: "completed", conclusion: controls.conclusion }
          : run;
      }
      const refs = [
        { name: "main", commit: { sha: controls.main ?? baseSha } },
        { name: "codex/feature", commit: { sha: controls.head } },
      ];
      if (url === "") return { full_name: repo, default_branch: "main" };
      if (url.startsWith("/branches?")) return controls.refs ?? refs;
      if (url.startsWith("/branches/"))
        return refs.find(
          (r) => r.name === decodeURIComponent(url.substring(10)),
        );
      if (url.startsWith("/issues?"))
        return [
          { number: 3, title: "issue", body: "details" },
          { number: 4, pull_request: {} },
        ];
      const pr = {
        number: 4,
        title: "fix",
        state: "open",
        head: { ref: "codex/feature", sha: controls.head },
        base: { ref: "main", sha: baseSha },
        changed_files: 2,
      };
      if (url.startsWith("/pulls?")) return [pr];
      if (url === "/pulls/4") return pr;
      if (url.startsWith("/pulls/4/files?"))
        return [
          { filename: "file.txt", patch: "+line" },
          { filename: "image.jpg" },
        ];
      throw Error("unexpected route " + url);
    },
  });
  const controller = new AbortController();
  t.after(() => controller.abort());
  const call = (op, args = {}, phone = false) =>
    session(
      { op, repo, id: randomUUID(), ...args },
      { phone, signal: controller.signal },
    );
  return { call, controls, writes, reads, approvals, controller, git, root };
}

test("Pages requires exact template, destination and approved branch even after review", async (t) => {
  const { call, controls, writes } = fixture(t);
  const site = await call("site");
  await assert.rejects(
    call("deploy", { ...site, url: "https://other.invalid" }),
    /重新预览/,
  );
  controls.accept = () => false;
  await assert.rejects(call("deploy", site), /未批准/);
  controls.accept = () => {
    controls.main = sha;
    return true;
  };
  await assert.rejects(call("deploy", site), /重新预览/);
  controls.template = Buffer.from("modified").toString("base64");
  await assert.rejects(call("site"), /模板/);
  assert.deepEqual(writes, []);
});
test("one approved dispatch monitors its own run and reports failure once", async (t) => {
  const { call, controls, writes, approvals } = fixture(t);
  await call("list", {}, true);
  const args = { ...(await call("site", {}, true)), id: randomUUID() };
  const result = await call("deploy", args, true);
  assert.match(result.url, /runs\/42$/);
  assert.deepEqual(await call("deploy", args, true), result);
  assert.equal(writes.length, 1);
  assert.deepEqual(writes[0].body, {
    ref: "main",
    inputs: { revision: baseSha },
  });
  assert.match(approvals.at(-1)[1], /对外公开/);
  assert.equal((await call("runs")).runs[0].watching, true);
  controls.conclusion = "failure";
  await t.waitFor(() => assert.equal(controls.notifications.length, 1), {
    timeout: 5000,
  });
  assert.deepEqual(controls.notifications, ["GitHub #42 运行未成功 · failure"]);
  assert.equal((await call("runs")).runs[0].watching, false);
});
test("manual monitoring stops cleanly and reports a prolonged outage", async (t) => {
  const { call, controls, controller } = fixture(t);
  await call("watch", { runId: 42 });
  await call("watch", { runId: 42, enabled: false });
  assert.equal((await call("runs")).runs[0].watching, false);
  await call("watch", { runId: 42 });
  controls.offline = true;
  await t.waitFor(() => assert.equal(controls.notifications.length, 1), {
    timeout: 5000,
  });
  assert.match(controls.notifications[0], /监控中断/);
  controls.offline = false;
  await call("watch", { runId: 42 });
  controller.abort();
  controls.conclusion = "success";
  await sleep(100);
  assert.equal(controls.notifications.length, 1);
});

test("exact GitHub root is required and sharing is approved once per session", async (t) => {
  const { root, call, controls, reads, approvals, git } = fixture(t);
  assert.equal(await githubRepository(root), repo);
  mkdirSync(join(root, "sub"));
  await assert.rejects(githubRepository(join(root, "sub")), /根目录/);
  controls.accept = () => false;
  await assert.rejects(call("list", {}, true), /未允许/);
  assert.deepEqual(reads, []);
  controls.accept = () => true;
  const result = await call("list", {}, true);
  assert.equal(result.issues.length, 1);
  assert.equal(result.pulls[0].sha, sha);
  assert.equal(result.branches[1].name, "codex/feature");
  await call("list", {}, true);
  assert.equal(approvals.length, 2);
  git(
    "remote",
    "set-url",
    "origin",
    "https://github.com.invalid/demo/project.git",
  );
  await assert.rejects(githubRepository(root), /单个/);
});

test("full pages are labeled and include the default branch even when it sorts later", async (t) => {
  const { call, controls } = fixture(t);
  controls.refs = Array.from({ length: 100 }, (_, i) => ({
    name: "feat/" + i,
    commit: { sha },
  }));
  const data = await call("list");
  assert.equal(data.branches.length, 101);
  assert.equal(data.branches[0].name, "main");
  assert.match(data.limits[0], /100/);
});
test("approval, replay and base commit checks protect issue, ref and draft PR", async (t) => {
  const { call, controls, writes } = fixture(t);
  controls.accept = () => false;
  await assert.rejects(call("issue", { title: "no" }), /未批准/);
  assert.deepEqual(writes, []);
  controls.accept = () => true;
  const args = { id: randomUUID(), title: "test", body: "text" };
  const receipt = await call("issue", args);
  assert.deepEqual(await call("issue", args), receipt);
  await assert.rejects(call("issue", { ...args, body: "changed" }), /编号/);
  assert.equal(writes.length, 1);
  await call("branch", { name: "codex/next", base: "main", baseSha });
  assert.deepEqual(writes[1], {
    url: "/git/refs",
    body: { ref: "refs/heads/codex/next", sha: baseSha },
  });
  await call("pull", {
    title: "pr",
    base: "main",
    head: "codex/feature",
    baseSha,
    sha,
  });
  assert.equal(writes[2].body.draft, true);
  await assert.rejects(
    call("branch", { name: "../bad", base: "main", baseSha }),
  );
  await assert.rejects(
    call("pull", {
      title: "pr",
      base: "main",
      head: "codex/feature",
      baseSha,
      sha: baseSha,
    }),
    /更新/,
  );
  assert.equal(writes.length, 3);
});
test("diff reports binary omissions, comment pins head and rejects a commit changed during review", async (t) => {
  const { call, controls, writes } = fixture(t);
  const params = { number: 4, sha, baseSha, body: "please test" };
  const diff = await call("diff", params);
  assert.equal(diff.files[0].partial, false);
  assert.equal(diff.files[1].partial, true);
  await call("comment", params);
  assert.deepEqual(writes[0], {
    url: "/pulls/4/reviews",
    body: { event: "COMMENT", body: params.body, commit_id: sha },
  });
  controls.accept = () => {
    controls.head = "3".repeat(40);
    return true;
  };
  await assert.rejects(call("comment", params), /已变化/);
  assert.equal(writes.length, 1);
});
test("changing origin or closing remote during approval prevents writes", async (t) => {
  const { call, controls, writes, controller, git } = fixture(t);
  controls.accept = () => {
    git("remote", "set-url", "origin", "https://github.com/other/example.git");
    return true;
  };
  await assert.rejects(call("issue", { title: "test" }), /变化/);
  git("remote", "set-url", "origin", "https://github.com/" + repo + ".git");
  controls.accept = () => {
    controller.abort();
    return true;
  };
  await assert.rejects(call("issue", { title: "test" }), {
    name: "AbortError",
  });
  assert.deepEqual(writes, []);
});
