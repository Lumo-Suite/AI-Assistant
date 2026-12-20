import assert from "node:assert/strict";
import { createServer } from "node:http";
import { mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { chromium } from "playwright-core";
import { openStore } from "../desktop/store.mjs";
import { openMailAdmin } from "../desktop/mail-admin.mjs";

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
const admin = await openMailAdmin({
  db,
  savePreferences: (data) => db.put("prefs", { id: "prefs", ...data }),
  storage: {
    decryptString: (value) => value.toString().slice("fixture-".length),
    isEncryptionAvailable: () => true,
    encryptString: (value) => Buffer.from("fixture-" + value),
  },
  verify: async (account, password) => {
    assert.equal(account.host, "imap.gmail.com");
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
  await secret.fill("invalid");
  await button("验证并更新").click();
  await page.getByText(/未能保存/).waitFor();
  assert.deepEqual(db.list("account"), [original]);
  await secret.fill("second");
  await button("验证并更新").click();
  await page.getByText("授权已更新").waitFor();
  const updated = db.list("account")[0];
  assert.equal(updated.id, original.id);
  assert.notEqual(updated.secret, original.secret);
  for (const width of [1200, 320]) {
    await page.setViewportSize({ width, height: 800 });
    assert.equal(
      await page.evaluate(() => document.documentElement.scrollWidth),
      width,
    );
    if (process.env.MAIL_QA_IMAGES)
      await page.screenshot({
        path: join(process.env.MAIL_QA_IMAGES, width + ".png"),
        fullPage: true,
      });
  }
  page.once("dialog", (d) => d.dismiss());
  await page.getByTitle("移除连接").click();
  assert.equal(db.list("account").length, 1);
  page.once("dialog", (d) => d.accept());
  await page.getByTitle("移除连接").click();
  await page.getByText("本机连接已移除").waitFor();
  assert.equal(db.list("account").length, 0);
  assert.equal(changes, 3);
  await button("模型服务").click();
  const name = page.getByLabel("模型名称");
  const endpoint = page.getByLabel("服务地址");
  const key = page.getByLabel("API Key");
  const approve = () => page.once("dialog", (d) => d.accept());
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
  await button("邮箱管理").click();
  await add("delayed");
  await waiting;
  await button("结束管理").click();
  await page.getByText("管理已结束").waitFor();
  for (let i = 0; admin.active() && i < 100; i++)
    await new Promise((r) => setTimeout(r, 10));
  assert.equal(admin.active(), false);
  release();
  const second = await openMailAdmin({ db, emit: () => {} });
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
  console.log("Browser mail and model workflows passed");
} finally {
  service.close();
  release?.();
  admin.close();
  await browser.close();
  rmSync(dir, { recursive: true, force: true });
}
