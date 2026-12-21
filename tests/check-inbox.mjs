import test from "node:test";
import assert from "node:assert/strict";
import { chromium } from "playwright-core";
import { join } from "node:path";

test(
  "inbox isolates slow accounts, retries failures and drops revoked content",
  { timeout: 30000 },
  async (t) => {
    const browser = await chromium.launch({
      channel: "chrome",
      headless: true,
    });
    t.after(() => browser.close());
    const page = await browser.newPage({
      viewport: { width: 950, height: 720 },
    });
    page.setDefaultTimeout(4500);
    const errors = [];
    page.on("pageerror", (err) => errors.push(err.message));
    await page.route("**/*", (route) => {
      const path = new URL(route.request().url()).pathname;
      if (!/^\/(index\.html|assets\/[\w.-]+\.(js|css))$/.test(path))
        return route.abort();
      return route.fulfill({ path: join("dist", path) });
    });
    await page.addInitScript(() => {
      const data = {
        accounts: ["fast", "slow"].map((id) => ({
          id,
          address: id + "@example.invalid",
          provider: "Gmail",
          revision: "one",
        })),
        follow: [],
        task: [],
        trip: [],
        chat: [],
        model: [],
        schedule: [],
        vacation: [],
        memory: [],
        doc: [],
        prefs: {},
        cities: [],
        tools: {},
        skills: [],
        providers: ["Gmail"],
      };
      window.fixture = { data, calls: [], hold: true };
      const f = window.fixture;
      window.assistant = {
        subscribe(fn) {
          f.refresh = () => fn({ type: "refresh" });
          return () => {};
        },
        async call(action, params) {
          if (action === "state") return structuredClone(data);
          if (action !== "mail") return [];
          const { op, account, revision } = params;
          if (op === "list") {
            f.calls.push(account);
            if (account === "slow" && f.hold)
              await new Promise((resolve, reject) => {
                f.release = () => resolve();
                f.fail = () => reject(Error("测试断网"));
              });
            return [
              {
                id: 1,
                subject: account + " " + revision,
                sender: "QA",
                received: account === "fast" ? 1000 : 2000,
                validity: "1",
                read: false,
                flagged: false,
              },
            ];
          }
          if (op === "body") return { body: account + " private body" };
          throw Error("Unexpected action");
        },
      };
    });
    await page.goto("http://inbox.invalid/index.html#main");
    await page.getByLabel("Language", { exact: true }).selectOption("zh-CN");
    await page.locator("nav").getByText("邮件", { exact: true }).click();
    const fetchMail = page.getByRole("button", { name: "收取邮件" });
    const fast = page.locator(".mail-title").filter({ hasText: "fast one" });
    const slow = page.locator(".mail-title").filter({ hasText: "slow one" });
    const choice = page.getByLabel("邮箱账号");
    const draft = page.getByPlaceholder("回复草稿");
    await fetchMail.click();
    await fast.click();
    await draft.fill("unfinished");
    await page.evaluate(() => window.fixture.fail());
    assert.equal(await draft.inputValue(), "unfinished");
    page.once("dialog", (d) => d.accept());
    await page.getByTitle("返回收件箱").click();
    await page.getByText(/测试断网/).waitFor();
    if (process.env.MAIL_QA_IMAGES)
      await page.screenshot({
        path: join(process.env.MAIL_QA_IMAGES, "inbox.png"),
      });
    await page.evaluate(() => {
      window.fixture.hold = false;
    });
    await page.getByTitle("重试 slow@example.invalid").click();
    await slow.waitFor();
    assert.deepEqual(await page.evaluate(() => window.fixture.calls), [
      "fast",
      "slow",
      "slow",
    ]);
    assert.equal(await fast.count(), 1);
    assert.equal(await page.getByText(/测试断网/).count(), 0);
    await fast.click();
    await draft.fill("preserve");
    await page.evaluate(() => {
      window.fixture.data.accounts[1].revision = "two";
      window.fixture.refresh();
    });
    await page.evaluate(
      () =>
        new Promise((r) =>
          requestAnimationFrame(() => requestAnimationFrame(r)),
        ),
    );
    assert.equal(await draft.inputValue(), "preserve");
    await page.evaluate(() => {
      window.fixture.data.accounts.shift();
      window.fixture.refresh();
    });
    await page.getByText(/邮箱连接已变化/).waitFor();
    assert.equal(await page.getByText("fast private body").count(), 0);
    assert.equal(await draft.count(), 0);
    assert.equal((await fast.count()) + (await slow.count()), 0);
    await choice.selectOption("slow");
    await page.evaluate(() => {
      window.fixture.hold = true;
    });
    await fetchMail.click();
    await page.waitForFunction(() => window.fixture.calls.length === 4);
    await choice.selectOption("all");
    await page.evaluate(() => {
      window.fixture.release();
      window.fixture.hold = false;
    });
    await page.getByText("尚未收取邮件").waitFor();
    await fetchMail.click();
    const updated = page.locator(".mail-title").filter({ hasText: "slow two" });
    await updated.waitFor();
    assert.equal(await updated.count(), 1);
    await choice.selectOption("slow");
    await page.evaluate(() => {
      window.fixture.hold = true;
    });
    await fetchMail.click();
    await page.waitForFunction(() => window.fixture.calls.length === 6);
    await page.evaluate(() => {
      window.fixture.data.accounts = [];
      window.fixture.refresh();
    });
    await page.getByText(/邮箱连接已变化/).waitFor();
    await page.evaluate(() => window.fixture.release());
    await page.evaluate(
      () =>
        new Promise((r) =>
          requestAnimationFrame(() => requestAnimationFrame(r)),
        ),
    );
    assert.equal(await choice.inputValue(), "apple");
    assert.equal(await updated.count(), 0);
    assert.equal(await fetchMail.isEnabled(), true);
    assert.deepEqual(errors, []);
  },
);
