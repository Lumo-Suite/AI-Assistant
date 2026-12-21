import assert from "node:assert/strict";
import { createServer } from "node:http";
import { mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { chromium } from "playwright-core";
import { openStore } from "../desktop/store.mjs";
import { openMailAdmin } from "../desktop/mail-admin.mjs";
import { setup, pairable } from "./remote-fixture.mjs";
import { randomUUID } from "node:crypto";

const dir = mkdtempSync(join(tmpdir(), "assistant-mail-"));
const db = openStore(dir);
const tests = [];
const service = createServer(async (req, res) => {
  let raw = "";
  for await (const part of req) raw += part;
  const body = JSON.parse(raw);
  tests.push({ path: req.url, auth: !!req.headers.authorization, body });
  res.writeHead(200, { "content-type": "application/json" });
  res.end(
    JSON.stringify({
      choices: body.model === "invalid" ? [] : [{ message: { content: "OK" } }],
    }),
  );
});
await new Promise((r) => service.listen(0, "127.0.0.1", r));
const url = "http://127.0.0.1:" + service.address().port + "/v1";
const browser = await chromium.launch({ channel: "chrome", headless: true });
let changes = 0,
  release,
  started;
const waiting = new Promise((resolve) => {
  started = resolve;
});
const cleanup = [];
const context = { after: (fn) => cleanup.unshift(fn) };
let remote;
const customHost = "imap.team.example.invalid";
const verified = [];
const admin = await openMailAdmin({
  db,
  getRemote: () => remote,
  stopRemote: () => {
    remote.close();
    remote = null;
  },
  savePreferences: (data) => db.put("prefs", { id: "prefs", ...data }),
  storage: {
    decryptString: (value) => value.toString().slice("fixture-".length),
    isEncryptionAvailable: () => true,
    encryptString: (value) => Buffer.from("fixture-" + value),
  },
  verify: async (account, password) => {
    verified.push(account.host);
    if (account.provider === "Outlook / Microsoft 365") {
      assert.equal(account.host, "outlook.office365.com");
      assert.equal(password, "test-access");
      return;
    }
    assert.equal(
      account.host,
      account.provider === "Gmail" ? "imap.gmail.com" : customHost,
    );
    if (password === "invalid") throw Error("Rejected");
    if (password === "delayed") {
      started();
      await new Promise((resolve) => {
        release = resolve;
      });
    }
  },
  emit: () => {
    changes++;
  },
});
try {
  const page = await browser.newPage();
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  await page.goto(admin.url);
  await page.getByLabel("Language", { exact: true }).selectOption("zh-CN");
  const address = page.getByLabel("邮箱地址");
  const secret = page.getByLabel("应用专用密码或邮箱授权码");
  const button = (name) => page.getByRole("button", { name, exact: true });
  const add = async (value) => {
    await address.fill("qa@example.invalid");
    await secret.fill(value);
    await button("验证并添加").click();
  };
  await add("first");
  await page.getByText("邮箱已连接").waitFor();
  assert.equal(new URL(page.url()).hash, "");
  const original = db.list("account")[0];
  assert.equal(original.address, "qa@example.invalid");
  assert.equal(await secret.inputValue(), "");
  await add("other");
  await page.getByText(/此邮箱已添加/).waitFor();
  assert.deepEqual(db.list("account"), [original]);
  await button("更新授权").click();
  const approve = () => page.once("dialog", (d) => d.accept());
  await secret.fill("invalid");
  approve();
  await button("验证并更新").click();
  await page.getByText(/未能保存/).waitFor();
  assert.deepEqual(db.list("account"), [original]);
  await secret.fill("second");
  const beforeChange = verified.length;
  const dialog = page.waitForEvent("dialog");
  const update = button("验证并更新").click();
  const warning = await dialog;
  assert.match(warning.message(), /尚未保存的回复/);
  await warning.dismiss();
  await update;
  assert.equal(verified.length, beforeChange);
  approve();
  await button("验证并更新").click();
  await page.getByText("授权已更新").waitFor();
  const updated = db.list("account")[0];
  assert.equal(updated.id, original.id);
  assert.notEqual(updated.secret, original.secret);
  const provider = page.getByLabel("邮件服务");
  const host = page.getByLabel(/IMAP 主机/);
  await secret.fill("stale");
  await provider.selectOption("自定义 IMAP");
  assert.equal(await secret.inputValue(), "");
  await host.fill("imap..invalid");
  const before = verified.length;
  approve();
  await add("malformed");
  await page.getByText(/主机名不含/).waitFor();
  assert.equal(verified.length, before);
  await secret.fill("stale");
  await host.fill(customHost.toUpperCase());
  assert.equal(await secret.inputValue(), "");
  page.once("dialog", (d) => d.dismiss());
  await add("cancel");
  assert.equal(verified.length, before);
  approve();
  await add("custom");
  const customRow = page.locator(".row").filter({ hasText: customHost });
  await customRow.waitFor();
  assert.equal(verified.at(-1), customHost);
  assert.equal(db.list("account").length, 2);
  const custom = db.list("account").find((x) => x.host === customHost);
  assert.equal(custom.address, updated.address);
  await customRow.getByTitle("更新授权").click();
  assert.equal(await host.isEditable(), false);
  assert.equal(await host.inputValue(), customHost);
  assert.equal(await secret.inputValue(), "");
  await secret.fill("invalid");
  approve();
  await button("验证并更新").click();
  await page.getByText(/未能保存/).waitFor();
  assert.deepEqual(db.get(custom.id), custom);
  assert.equal(await secret.inputValue(), "");
  for (const width of [1200, 320]) {
    await page.setViewportSize({ width, height: 800 });
    assert.equal(
      await page.evaluate(() => document.documentElement.scrollWidth),
      width,
    );
    if (process.env.MAIL_QA_IMAGES)
      await page.screenshot({
        path: join(process.env.MAIL_QA_IMAGES, "custom" + width + ".png"),
        fullPage: true,
      });
  }
  await secret.fill("updated");
  approve();
  await button("验证并更新").click();
  await page.getByText("授权已更新").waitFor();
  assert.notEqual(db.get(custom.id).secret, custom.secret);
  assert.deepEqual(db.get(updated.id), updated);
  approve();
  await customRow.getByTitle("移除连接").click();
  await customRow.waitFor({ state: "detached" });
  assert.deepEqual(db.list("account"), [updated]);
  page.once("dialog", (d) => d.dismiss());
  await page.getByTitle("移除连接").click();
  assert.equal(db.list("account").length, 1);
  page.once("dialog", (d) => d.accept());
  await page.getByTitle("移除连接").click();
  await page.getByText("本机连接已移除").waitFor();
  assert.equal(db.list("account").length, 0);
  assert.equal(changes, 6);
  const outlook = "Outlook / Microsoft 365";
  const clientId = randomUUID();
  const begin = async () => {
    await provider.selectOption(outlook);
    await address.fill("test@example.invalid");
    await page.getByLabel("Microsoft 应用 ID").fill(clientId);
    await button("准备 Microsoft 登录").click();
    await page.getByText("等待 Microsoft 授权").waitFor();
    assert.equal(await secret.count(), 0);
    assert.equal(
      await page.evaluate(() => document.documentElement.scrollWidth),
      320,
    );
  };
  await begin();
  await button("取消登录").click();
  await page.getByText("等待 Microsoft 授权").waitFor({ state: "detached" });
  assert.equal(db.list("account").length, 0);
  await begin();
  const originalFetch = globalThis.fetch;
  let googleMode = false;
  globalThis.fetch = async (target, options) => {
    assert.equal(
      String(target),
      googleMode
        ? "https://oauth2.googleapis.com/token"
        : "https://login.microsoftonline.com/common/oauth2/v2.0/token",
    );
    if (googleMode)
      assert.equal(
        new URLSearchParams(options.body).get("client_secret"),
        "test-app",
      );
    assert.equal(new URLSearchParams(options.body).get("code"), "test-code");
    return Response.json({
      token_type: "Bearer",
      access_token: "test-access",
      refresh_token: "test-refresh",
      expires_in: 3600,
    });
  };
  try {
    await page
      .context()
      .route("https://login.microsoftonline.com/**", async (route) => {
        const params = new URL(route.request().url()).searchParams;
        assert.equal(params.get("client_id"), clientId);
        assert.equal(params.get("login_hint"), "test@example.invalid");
        await route.fulfill({
          status: 302,
          headers: {
            location:
              params.get("redirect_uri") +
              "?code=test-code&state=" +
              params.get("state"),
          },
        });
      });
    const opening = page.context().waitForEvent("page", { timeout: 5000 });
    await button("登录 Microsoft").click();
    const callback = await opening;
    await callback.getByText(/可关闭此标签页/).waitFor({ timeout: 5000 });
    await callback.close();
    await page.getByText("邮箱已连接").waitFor();
    assert.equal(db.list("account")[0].provider, outlook);
    await button("更新授权").click();
    assert.equal(
      await page.getByLabel("Microsoft 应用 ID").inputValue(),
      clientId,
    );
    assert.equal(await address.isEditable(), false);
    await button("取消").click();
    approve();
    await page.getByTitle("移除连接").click();
    await page.getByText("本机连接已移除").waitFor();
    assert.equal(db.list("account").length, 0);
    googleMode = true;
    await add("first");
    await page.getByText("邮箱已连接").waitFor();
    const gmailId = db.list("account")[0].id;
    await button("更新授权").click();
    const method = page.getByLabel("登录方式");
    await secret.fill("unused");
    await method.selectOption("google");
    assert.equal(await secret.count(), 0);
    const id = page.getByLabel("Google 桌面客户端 ID");
    const appKey = page.getByLabel("Google 客户端密钥");
    await appKey.fill("unused");
    await id.fill("123-test.apps.googleusercontent.com");
    assert.equal(await appKey.inputValue(), "");
    await appKey.fill("test-app");
    await page
      .context()
      .route("https://accounts.google.com/**", async (route) => {
        const params = new URL(route.request().url()).searchParams;
        assert.equal(params.get("login_hint"), "qa@example.invalid");
        assert.equal(params.has("client_secret"), false);
        await route.fulfill({
          status: 302,
          headers: {
            location:
              params.get("redirect_uri") +
              "?code=test-code&state=" +
              params.get("state"),
          },
        });
      });
    approve();
    await button("准备 Google 登录").click();
    await page.getByText("等待 Google 授权").waitFor();
    assert.equal(await appKey.inputValue(), "");
    assert.equal(
      await page.evaluate(() => document.documentElement.scrollWidth),
      320,
    );
    const openingGoogle = page
      .context()
      .waitForEvent("page", { timeout: 5000 });
    await button("登录 Google").click();
    const googleCallback = await openingGoogle;
    await googleCallback.getByText(/可关闭此标签页/).waitFor({ timeout: 5000 });
    await googleCallback.close();
    await page.getByText("邮箱已连接").waitFor();
    assert.equal(db.list("account").length, 1);
    assert.equal(db.list("account")[0].id, gmailId);
    assert.equal(
      await page.getByText("管理 Google 授权").getAttribute("href"),
      "https://myaccount.google.com/connections",
    );
    await button("更新授权").click();
    assert.equal(await id.inputValue(), "123-test.apps.googleusercontent.com");
    assert.equal(await appKey.inputValue(), "");
    assert.equal(await appKey.getAttribute("required"), null);
    assert.equal(await method.count(), 0);
    await button("取消").click();
    approve();
    await page.getByTitle("移除连接").click();
    await page.getByText("本机连接已移除").waitFor();
    assert.equal(db.list("account").length, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
  await button("模型服务").click();
  const name = page.getByLabel("模型名称");
  const endpoint = page.getByLabel("服务地址");
  const key = page.getByLabel("API Key");
  await endpoint.fill(url);
  await name.fill("local");
  await key.fill("sample");
  await page.getByLabel("支持图片输入").check();
  approve();
  await button("测试连接").click();
  await page.getByText("连接成功").waitFor();
  assert.equal(db.list("model").length, 0);
  assert.deepEqual(tests[0].body.messages, [
    { role: "user", content: "Reply OK" },
  ]);
  approve();
  await button("保存").click();
  await page.getByText("模型配置已保存").waitFor();
  const first = db.list("model")[0];
  assert.equal(first.vision, true);
  assert.equal(db.get("prefs").modelId, first.id);
  await endpoint.fill(url);
  await name.fill("other");
  await button("保存").click();
  await page.getByText("other", { exact: true }).waitFor();
  assert.equal(db.get("prefs").modelId, first.id);
  const row = page.locator(".row").filter({ hasText: "local" });
  await row.getByTitle("编辑模型").click();
  assert.equal(await key.inputValue(), "");
  approve();
  await button("测试连接").click();
  await page.getByText("连接成功").waitFor();
  assert.equal(tests.at(-1).auth, true);
  await key.fill("not-submitted");
  await endpoint.fill(url + "/second");
  assert.equal(await key.inputValue(), "");
  approve();
  await button("测试连接").click();
  await page.getByText("连接成功").waitFor();
  assert.equal(tests.at(-1).auth, false);
  await name.fill("invalid");
  approve();
  await button("测试连接").click();
  await page.getByText(/连接未成功/).waitFor();
  assert.deepEqual(db.get(first.id), first);
  await page.getByTitle("取消编辑").click();
  approve();
  await button("设为默认").click();
  await page.getByText("已切换默认模型").waitFor();
  assert.notEqual(db.get("prefs").modelId, first.id);
  await row.getByTitle("编辑模型").click();
  for (const width of [1200, 320]) {
    await page.setViewportSize({ width, height: 900 });
    assert.equal(
      await page.evaluate(() => document.documentElement.scrollWidth),
      width,
    );
    if (process.env.MAIL_QA_IMAGES)
      await page.screenshot({
        path: join(process.env.MAIL_QA_IMAGES, "model" + width + ".png"),
        fullPage: true,
      });
  }
  await page.getByText("清除已保存的密钥").click();
  await button("保存").click();
  await page.getByText("模型配置已保存").waitFor();
  assert.equal(db.get(first.id).secret, "");
  approve();
  await row.getByTitle("删除模型").click();
  await page.getByText("模型配置已删除").waitFor();
  assert.equal(db.list("model").length, 1);
  const project = setup(context);
  const calls = [];
  const a = await pairable(context, project, calls);
  remote = a.remote;
  await a.pair();
  const firstJob = { id: randomUUID(), text: "sensitive task" };
  const queued = { id: randomUUID(), text: "private queued", enqueue: true };
  for (const job of [firstJob, queued])
    assert.equal((await a.post("start", job))[0], 200);
  const status = page.waitForResponse(async (response) => {
    if (!response.url().endsWith("/mail")) return false;
    return response.request().postDataJSON().op === "remoteStatus";
  });
  await button("远程工作").click();
  assert.doesNotMatch(
    await (await status).text(),
    /private diff|sensitive task|private queued|fingerprint|"qr"/,
  );
  await page.getByText("排队 1 项 · 待恢复 0 项").waitFor();
  for (const width of [1200, 320]) {
    await page.setViewportSize({ width, height: 800 });
    assert.equal(
      await page.evaluate(() => document.documentElement.scrollWidth),
      width,
    );
    if (process.env.MAIL_QA_IMAGES)
      await page.screenshot({
        path: join(process.env.MAIL_QA_IMAGES, "remote" + width + ".png"),
        fullPage: true,
      });
  }
  approve();
  await button("取消排队").click();
  await page.getByText("排队 0 项 · 待恢复 0 项").waitFor();
  assert.deepEqual(
    project
      .journal()
      .load()
      .map((j) => j.taskId),
    [firstJob.id],
  );
  approve();
  await button("取消任务").click();
  await page.getByTitle("刷新远程状态").click();
  await page.getByText("当前状态 · 已取消").waitFor();
  assert.deepEqual(calls, ["sensitive task"]);
  remote.close();
  const b = await pairable(context, project, calls);
  await b.pair();
  remote = b.remote;
  approve();
  await button("关闭远程工作").click();
  await page.getByText(/连接或任务已变化/).waitFor();
  assert.equal(remote, b.remote);
  assert.equal(
    (await b.post("start", { id: randomUUID(), text: "private new task" }))[0],
    200,
  );
  await page.getByTitle("刷新远程状态").click();
  await page.getByText("当前状态 · 等待审批").waitFor();
  const promoted = {
    id: randomUUID(),
    text: "private promoted",
    enqueue: true,
  };
  assert.equal((await b.post("start", promoted))[0], 200);
  await page.getByTitle("刷新远程状态").click();
  await page.getByText("排队 1 项 · 待恢复 0 项").waitFor();
  page.once("dialog", async (dialog) => {
    remote.cancel(remote.snapshot().taskId);
    await new Promise((resolve) => setImmediate(resolve));
    await dialog.accept();
  });
  await button("取消排队").click();
  await page.getByText(/连接或任务已变化/).waitFor();
  assert.equal(remote.snapshot().taskId, promoted.id);
  assert.equal(remote.snapshot().status, "等待审批");
  assert.equal(project.journal().load()[0].taskId, promoted.id);
  approve();
  await button("关闭远程工作").click();
  await page.getByText("远程工作未开启").waitFor();
  assert.equal(remote, null);
  assert.deepEqual(project.journal().load(), []);
  await button("邮箱管理").click();
  await add("delayed");
  await waiting;
  await button("结束管理").click();
  await page.getByText("管理已结束").waitFor();
  for (let i = 0; admin.active() && i < 100; i++)
    await new Promise((r) => setTimeout(r, 10));
  assert.equal(admin.active(), false);
  release();
  const second = await openMailAdmin({ db, language: "zh-CN", emit: () => {} });
  try {
    await page.goto(second.url);
    await address.waitFor();
    await secret.fill("not-submitted");
    second.close();
    await page.getByText("管理已结束").waitFor({ timeout: 10000 });
    assert.equal(await secret.count(), 0);
    assert.equal(await address.count(), 0);
  } finally {
    second.close();
  }
  await browser.close();
  assert.equal(db.list("account").length, 0);
  assert.deepEqual(errors, []);
  console.log("Browser mailbox, model and remote project workflows passed");
} finally {
  service.close();
  for (const fn of cleanup) fn();
  release?.();
  admin.close();
  await browser.close();
  rmSync(dir, { recursive: true, force: true });
}
