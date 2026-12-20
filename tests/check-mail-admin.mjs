import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { chromium } from "playwright-core";
import { openStore } from "../desktop/store.mjs";
import { openMailAdmin } from "../desktop/mail-admin.mjs";

const dir = mkdtempSync(join(tmpdir(), "assistant-mail-"));
const db = openStore(dir);
const browser = await chromium.launch({ channel: "chrome", headless: true });
let changes = 0,
  release,
  started;
const waiting = new Promise((resolve) => {
  started = resolve;
});
const admin = await openMailAdmin({
  db,
  storage: {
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
  console.log("Webmail browser workflow passed");
} finally {
  release?.();
  admin.close();
  await browser.close();
  rmSync(dir, { recursive: true, force: true });
}
