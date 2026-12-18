import { get } from "node:https";
import { lookup } from "node:dns";
import { BlockList, isIP } from "node:net";
import { createHash } from "node:crypto";
import { chromium } from "playwright-core";
import { projectAction, verifyTable } from "./project.mjs";

const excluded = new BlockList();
for (const [prefix, bits] of [
  ["0.0.0.0", 8],
  ["10.0.0.0", 8],
  ["100.64.0.0", 10],
  ["127.0.0.0", 8],
  ["169.254.0.0", 16],
  ["172.16.0.0", 12],
  ["192.0.0.0", 24],
  ["192.0.2.0", 24],
  ["192.168.0.0", 16],
  ["198.18.0.0", 15],
  ["198.51.100.0", 24],
  ["203.0.113.0", 24],
  ["224.0.0.0", 3],
])
  excluded.addSubnet(prefix, bits);

export function tableSource(value) {
  if (
    typeof value !== "string" ||
    value.length > 1500 ||
    /[\s\\?#]/.test(value)
  )
    throw Error("请输入不带查询参数的公开 HTTPS 网址");
  let url;
  try {
    url = new URL(value);
  } catch {
    throw Error("请核对网页地址");
  }
  if (
    url.protocol !== "https:" ||
    url.port ||
    url.username ||
    url.password ||
    isIP(url.hostname) ||
    !/^[a-z0-9.-]+\.[a-z]{2,}$/.test(url.hostname) ||
    /\.(local|localhost|internal|home|lan)$/.test(url.hostname)
  )
    throw Error("仅支持公开 HTTPS 网页");
  return url.href;
}

// Use the checked address for the actual connection. No redirects or cookies.
async function download(url, signal) {
  const response = await new Promise((resolve, reject) => {
    get(
      url,
      {
        signal: AbortSignal.any([signal, AbortSignal.timeout(15000)]),
        agent: false,
        family: 4,
        lookup(host, _, done) {
          lookup(host, { family: 4 }, (error, address) => {
            if (error || excluded.check(address))
              return done(Error("地址不可用"));
            done(null, address, 4);
          });
        },
        headers: { Accept: "text/html", "User-Agent": "AI-Assistant/1.0" },
      },
      resolve,
    ).on("error", reject);
  });
  if (
    response.statusCode !== 200 ||
    !/^text\/html(?:;|$)/i.test(response.headers["content-type"] ?? "")
  ) {
    response.destroy();
    throw Error("请提供可直接访问的 HTML 网页");
  }
  const chunks = [];
  let length = 0;
  for await (const chunk of response) {
    length += chunk.length;
    if (length > 2 * 1024 * 1024) throw Error("网页超过 2 MB");
    chunks.push(chunk);
  }
  return new TextDecoder("utf-8", { fatal: true }).decode(
    Buffer.concat(chunks),
  );
}

export async function renderTable(html, index, signal) {
  signal.throwIfAborted();
  const browser = await chromium.launch({ channel: "chrome", timeout: 15000 });
  const close = () => void browser.close().catch(() => {});
  signal.addEventListener("abort", close, { once: true });
  try {
    signal.throwIfAborted();
    const page = await browser.newPage({
      javaScriptEnabled: false,
      offline: true,
      serviceWorkers: "block",
      acceptDownloads: false,
    });
    await page.route("**/*", (route) => route.abort());
    await page.setContent(
      "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'\">" +
        html,
      { timeout: 8000 },
    );
    const tables = page.locator("table:visible");
    const count = await tables.count();
    if (index > count) throw Error("可见表格共 " + count + " 张，请核对序号");
    const rows = await tables.nth(index - 1).evaluate(
      (table) => {
        if (table.querySelector("table") || table.rows.length > 1000)
          return null;
        const result = [];
        let size = 0;
        for (const row of table.rows) {
          if (!row.getClientRects().length) continue;
          const cells = [];
          for (const cell of row.cells) {
            if (cell.colSpan !== 1 || cell.rowSpan !== 1 || cells.length >= 80)
              return null;
            const value =
              cell.getClientRects().length &&
              getComputedStyle(cell).visibility === "visible"
                ? cell.innerText.replace(/\s+/g, " ").trim()
                : "";
            size += value.length;
            if (size > 128000) return null;
            cells.push(value);
          }
          if (
            !cells.length ||
            (result.length && result[0].length !== cells.length)
          )
            return null;
          result.push(cells);
        }
        return result;
      },
      undefined,
      { timeout: 5000 },
    );
    if (!rows?.length)
      throw Error("需规则表格，最多 1000 行、80 列，不支持合并单元格");
    return rows;
  } finally {
    signal.removeEventListener("abort", close);
    await browser.close();
  }
}

export async function exportTable(
  context,
  { url, index, taskId },
  fetchHtml = download,
) {
  const source = tableSource(url);
  if (
    !Number.isInteger(index) ||
    index < 1 ||
    index > 100 ||
    !/^[a-f0-9-]{36}$/i.test(taskId)
  )
    throw Error("表格请求无效");
  const { signal, approve, progress } = context;
  if (!(await approve(source, index))) throw Error("Mac 已拒绝读取网页");
  signal.throwIfAborted();
  progress("读取公开网页");
  let html;
  try {
    html = await fetchHtml(source, signal);
  } catch {
    throw Error("网页无法读取，请核对网址、网络和 UTF-8 编码");
  }
  progress("Chrome 提取第 " + index + " 张表格");
  const rows = await renderTable(html, index, signal).catch((error) => {
    if (/^(可见表格共|需规则表格)/.test(error.message)) throw error;
    throw Error("表格读取失败，请检查电脑上的 Chrome 和网页格式");
  });
  const quote = (value) => {
    const clean = value
      .replace(
        /[\x00-\x1f\u007f\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]/g,
        "",
      )
      .trim();
    const prefix =
      /^[=+\-@＝＋－＠]/.test(clean) && !/^-\d+(\.\d+)?$/.test(clean)
        ? "'"
        : "";
    return '"' + prefix + clean.replaceAll('"', '""') + '"';
  };
  const text =
    "\uFEFF" +
    rows.map((row) => row.map(quote).join(",")).join("\r\n") +
    "\r\n";
  if (Buffer.byteLength(text) > 256 * 1024) throw Error("CSV 超过 256 KB");
  const path = "table-" + taskId + ".csv";
  await projectAction(
    { ...context, createTable: true },
    { op: "write", path, text },
  );
  const actual = await verifyTable(context.root, path, text);
  return {
    path,
    bytes: actual.length,
    sha256: createHash("sha256").update(actual).digest("hex"),
    rows: rows.length,
    columns: rows[0].length,
  };
}
