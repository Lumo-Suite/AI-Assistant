import {
  realpath,
  readdir,
  lstat,
  writeFile,
  copyFile,
  unlink,
  constants,
  mkdir,
} from "node:fs/promises";
import {
  join,
  resolve,
  dirname,
  basename,
  relative,
  isAbsolute,
} from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { chromium } from "playwright-core";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { readDocument } from "./store.mjs";
const exec = promisify(execFile);

export const toolCatalog = {
  remember:
    "Save an explicit personal fact or preference. {text,category}. For inferred information set pending:true.",
  knowledge: "Search personal documents. {query}. Cite returned name and part.",
  schedule:
    'Set reminder or scheduled assistant task. {text,time:ISO date with offset,repeat:"once"|"daily"|"weekly",auto:boolean}. auto means run model at this time.',
  files:
    'Operate relative to the user-selected directory. {op:"list"|"read"|"write"|"move"|"mkdir"|"delete",path,text?,to?}. Describe organization plan before changing files.',
  web: 'Isolated browser. {op:"open"|"read"|"click"|"fill",url?,selector?,text?}. Use CSS selectors. Open first.',
  mac: 'Control a running macOS app. {bundle,op:"open"|"windows"|"new"|"type"|"click"|"screenshot",text?,x?,y?}. Apple Notes is com.apple.Notes. new sends Cmd+N. Screenshot is saved locally.',
  mcp: "Use enabled MCP service. {server,tool?,args?}. Omit tool to list.",
};
export async function confined(root, path, create = false) {
  const base = await realpath(root);
  const candidate = resolve(base, path);
  const check = (target) => {
    const diff = relative(base, target);
    if (diff === ".." || diff.startsWith("../") || isAbsolute(diff))
      throw Error("超出授权目录");
  };
  check(candidate);
  if (candidate === base) return base;
  check(await realpath(dirname(candidate)));
  try {
    const info = await lstat(candidate);
    if (info.isSymbolicLink() || (info.nlink > 1 && info.isFile()))
      throw Error("请选择普通文件或目录");
    check(await realpath(candidate));
  } catch (error) {
    if (!create || error.code !== "ENOENT") throw error;
  }
  return candidate;
}

export function taskTools({
  store,
  task,
  signal,
  approve,
  selectFolder,
  native,
  capture,
  home,
}) {
  let root, browser, page;
  const allowed = new Set();
  const origins = new Set();
  const requireAccess = async (scope, detail, once = false) => {
    signal.throwIfAborted();
    if (!once && allowed.has(scope)) return;
    if (!(await approve(scope, detail))) throw Error("用户拒绝操作");
    signal.throwIfAborted();
    if (!once) allowed.add(scope);
  };
  async function files({ op, path = ".", text, to }) {
    if (!root) root = await selectFolder();
    if (!root) throw Error("未选择目录");
    const target = await confined(root, path, ["write", "mkdir"].includes(op));
    signal.throwIfAborted();
    if (op === "list")
      return (await readdir(target, { withFileTypes: true }))
        .slice(0, 300)
        .map((f) => f.name + (f.isDirectory() ? "/" : ""));
    if (op === "read") return (await readDocument(target)).slice(0, 24000);
    if (target === root) throw Error("请选择子目录或文件");
    const destination = op === "move" ? await confined(root, to, true) : null;
    await requireAccess(
      "文件操作",
      op +
        " " +
        target +
        (destination ? " → " + destination : "") +
        (text ? "\n" + text : ""),
      true,
    );
    await confined(root, path, ["write", "mkdir"].includes(op));
    if (op === "mkdir") await mkdir(target);
    else if (op === "delete") await unlink(target);
    else if (op === "write") {
      try {
        await writeFile(target, text, { flag: "wx" });
      } catch (e) {
        if (e.code !== "EEXIST") throw e;
        await requireAccess("覆盖已有文件", target, true);
        await confined(root, path);
        await writeFile(target, text, {
          flag: constants.O_WRONLY | constants.O_TRUNC | constants.O_NOFOLLOW,
        });
      }
    } else if (op === "move") {
      await confined(root, to, true);
      await copyFile(target, destination, constants.COPYFILE_EXCL);
      await unlink(target);
    } else throw Error("不支持该文件操作");
    return "完成 " + basename(target);
  }
  async function web({ op, url, selector, text }) {
    if (op === "open") {
      const parsed = new URL(url);
      if (!["http:", "https:"].includes(parsed.protocol))
        throw Error("请选择网页地址");
      await requireAccess("浏览 " + parsed.origin, url);
      origins.add(parsed.origin);
      if (!browser) {
        browser = await chromium.launch({ channel: "chrome", headless: false });
        const context = await browser.newContext({
          acceptDownloads: false,
          serviceWorkers: "block",
        });
        page = await context.newPage();
        page.setDefaultTimeout(12000);
        await context.route("**/*", async (route) => {
          const request = route.request();
          const address = new URL(request.url());
          if (!["http:", "https:"].includes(address.protocol))
            return route.abort();
          if (request.isNavigationRequest() && !origins.has(address.origin))
            return route.abort();
          return route.continue();
        });
        context.on("page", (popup) => popup.close().catch(() => {}));
      }
      signal.throwIfAborted();
      await page.goto(url, { waitUntil: "domcontentloaded" });
    }
    if (!page) throw Error("请先打开网页");
    if (["click", "fill"].includes(op)) {
      const current = page.url();
      const locator = page.locator(selector).first();
      const label = await locator.evaluate((el) => el.outerHTML.slice(0, 400));
      await requireAccess(
        "网页操作",
        current + "\n" + op + " " + label + "\n" + (text || ""),
        true,
      );
      if (current !== page.url()) throw Error("页面已改变");
      if (op === "click") await locator.click();
      else await locator.fill(text);
    }
    return {
      url: page.url(),
      title: await page.title(),
      text: (await page.locator("body").innerText()).slice(0, 16000),
      inputs: await page
        .locator("input,textarea,button")
        .evaluateAll((nodes) =>
          nodes
            .slice(0, 50)
            .map((el) => [
              el.tagName,
              el.id,
              el.getAttribute("name"),
              el.getAttribute("placeholder"),
            ]),
        ),
    };
  }
  async function mac({ bundle, op, text, x, y }) {
    if (!/^[a-zA-Z0-9]+[.][\w.-]+$/.test(bundle)) throw Error("应用标识无效");
    await requireAccess("应用 " + bundle, "允许在本次任务中打开和查看该应用");
    if (op === "open") {
      await exec("/usr/bin/open", ["-b", bundle], { signal });
      return "已请求打开";
    }
    if (op !== "windows")
      await requireAccess(
        "操作 " + bundle,
        op + " " + (text ?? [x, y].join(" ")),
        true,
      );
    if (op === "screenshot") return capture(bundle, home);
    if (!["windows", "click", "type", "new"].includes(op))
      throw Error("操作不支持");
    const args =
      op === "type" ? [text] : op === "click" ? [String(x), String(y)] : [];
    return (await exec(native, [op, bundle, ...args], { signal })).stdout;
  }
  async function mcp({ server, tool, args }) {
    const service = store
      .list("server")
      .find((s) => s.name === server && s.enabled);
    if (!service) throw Error("服务未启用");
    await requireAccess("MCP " + server, service.url);
    const client = new Client({ name: "ai-assistant", version: "1.0" });
    try {
      await client.connect(
        new StreamableHTTPClientTransport(new URL(service.url)),
      );
      if (!tool) return (await client.listTools()).tools;
      await requireAccess("调用 " + tool, JSON.stringify(args), true);
      return (
        await client.callTool(
          { name: tool, arguments: args || {} },
          undefined,
          { signal },
        )
      ).content;
    } finally {
      await client.close();
    }
  }
  const methods = {
    files,
    web,
    mac,
    mcp,
    knowledge: ({ query }) => store.search(query),
    remember: async ({ text, category, pending }) => {
      const candidate =
        pending || !/(记住|记下|记得|remember)/i.test(task.text);
      if (!candidate) await requireAccess("写入记忆", text, true);
      const result = store.remember(
        text,
        category || "事实",
        task.text,
        !!candidate,
      );
      return result.pending ? "待用户确认" : "已保存";
    },
    schedule: async ({ text, time, repeat = "once", auto = false }) => {
      const when = Date.parse(time);
      if (!Number.isFinite(when) || when < Date.now())
        throw Error("请选择未来时间");
      await requireAccess(
        auto ? "创建自动化" : "设置提醒",
        text + "\n" + new Date(when).toLocaleString() + " · " + repeat,
        true,
      );
      return store.schedule({ text, time: when, repeat, auto });
    },
  };
  return {
    async invoke(action, data) {
      signal.throwIfAborted();
      if (!Object.hasOwn(methods, action)) throw Error("未知工具");
      return await methods[action](data);
    },
    async close() {
      await browser?.close();
    },
  };
}
