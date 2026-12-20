import { fromBufferPromise } from "yauzl";
import { SaxesParser } from "saxes";
import { posix } from "node:path";
import { buffer as collect } from "node:stream/consumers";

const limit = 32 * 1024 * 1024;
const off = (value) => /^(0|off|false)$/i.test(value);
const hidden = (value) => value !== undefined && !off(value);
const children = (node, name) => node.children.filter((n) => n.name === name);
const child = (node, name) => node.children.find((n) => n.name === name);
function* descendants(node, name) {
  for (const n of node.children) {
    if (n.name === name) yield n;
    else yield* descendants(n, name);
  }
}

function parse(bytes) {
  const parser = new SaxesParser({ xmlns: true });
  const root = { children: [] };
  const stack = [root];
  let count = 0;
  parser.on("doctype", () => {
    throw Error("不支持带文档类型声明的 Office 文件");
  });
  parser.on("opentag", (tag) => {
    if (++count > 350000 || stack.length > 100)
      throw Error("文档结构过大，请拆分文件");
    const attrs = Object.create(null);
    for (const attr of Object.values(tag.attributes)) {
      const key = attr.uri.endsWith("/relationships")
        ? "rel:" + attr.local
        : attr.local;
      attrs[key] = attr.value;
    }
    const node = { name: tag.local, attrs, children: [], text: "" };
    stack.at(-1).children.push(node);
    stack.push(node);
  });
  const text = (s) => {
    if (stack.length > 1) stack.at(-1).text += s;
  };
  parser.on("text", text);
  parser.on("cdata", text);
  parser.on("closetag", () => stack.pop());
  parser.write(new TextDecoder("utf-8", { fatal: true }).decode(bytes)).close();
  return root.children[0];
}

function paragraphs(node, word, line) {
  const ignored = new Set([
    "del",
    "moveFrom",
    "instrText",
    "delText",
    "fallback",
    "Fallback",
    "extLst",
    "pPr",
    "rPr",
  ]);
  let paragraph = "";
  function walk(n) {
    if (ignored.has(n.name)) return;
    if (word && n.name === "r") {
      const props = child(n, "rPr");
      if (
        props?.children.some(
          (p) =>
            ["vanish", "webHidden", "specVanish"].includes(p.name) &&
            !off(p.attrs.val),
        )
      )
        return;
    }
    if (
      !word &&
      n.children.some(
        (p) =>
          p.name.startsWith("nv") && hidden(child(p, "cNvPr")?.attrs.hidden),
      )
    )
      return;
    if (n.name === "t") paragraph += n.text;
    else if (n.name === "tab") paragraph += "\t";
    else if (n.name === "br" || n.name === "cr") paragraph += "\n";
    else for (const c of n.children) walk(c);
    if (n.name === "p" && paragraph) {
      line(paragraph);
      paragraph = "";
    }
  }
  walk(node);
}

function richText(node) {
  return node.children
    .map((n) =>
      n.name === "t"
        ? n.text
        : n.name === "r"
          ? (child(n, "t")?.text ?? "")
          : "",
    )
    .join("");
}
function sheetText(sheet, strings, line) {
  const excluded = new Uint8Array(16385);
  let ranges = 0;
  for (const col of descendants(sheet, "col")) {
    if (!hidden(col.attrs.hidden) && Number(col.attrs.width) !== 0) continue;
    const from = Number(col.attrs.min),
      to = Number(col.attrs.max);
    if (
      !Number.isInteger(from) ||
      !Number.isInteger(to) ||
      from < 1 ||
      to > 16384 ||
      to < from
    )
      throw Error("工作表列范围无效");
    if (++ranges > 16384) throw Error("工作表列范围过多");
    excluded.fill(1, from, to + 1);
  }
  const zeroHeight = hidden(child(sheet, "sheetFormatPr")?.attrs.zeroHeight);
  const data = child(sheet, "sheetData");
  if (!data) return;
  let positions = 0;
  for (const row of children(data, "row")) {
    if (
      hidden(row.attrs.hidden) ||
      Number(row.attrs.ht) === 0 ||
      (zeroHeight && !row.attrs.ht && !off(row.attrs.hidden))
    )
      continue;
    const fields = [];
    let rowLength = 0;
    let previous = 0;
    for (const cell of children(row, "c")) {
      let column = previous + 1;
      if (cell.attrs.r) {
        const m = /^([A-Z]{1,3})[1-9]\d*$/.exec(cell.attrs.r);
        if (!m) throw Error("单元格位置无效");
        column = 0;
        for (const letter of m[1])
          column = column * 26 + letter.charCodeAt(0) - 64;
      }
      if (column <= previous || column > 16384) throw Error("工作表列号无效");
      positions += column - previous;
      if (positions > 1000000) throw Error("工作表过大，请拆分表格");
      for (let i = previous + 1; i < column; i++)
        if (!excluded[i]) fields.push("");
      previous = column;
      if (excluded[column]) continue;
      let value = child(cell, "v")?.text ?? "";
      if (child(cell, "f")) value = "[公式]";
      else if (cell.attrs.t === "s") {
        if (!/^\d+$/.test(value) || strings[Number(value)] === undefined)
          throw Error("共享文本编号无效");
        value = strings[Number(value)];
      } else if (cell.attrs.t === "inlineStr")
        value = richText(child(cell, "is") ?? cell);
      else if (cell.attrs.t === "b") value = value === "1" ? "TRUE" : "FALSE";
      rowLength += value.length;
      if (rowLength > 1000000) throw Error("单行内容过长，请拆分表格");
      fields.push(value);
    }
    if (fields.some(Boolean)) line(fields.join("\t"));
  }
}

export async function officeText(buffer, type) {
  const zip = await fromBufferPromise(buffer, { autoClose: false });
  try {
    const entries = new Map();
    let total = 0;
    for await (const entry of zip.eachEntry()) {
      total += entry.uncompressedSize;
      if (total > limit || entries.size >= 2000)
        throw Error("Office 文件展开后过大");
      if (entries.has(entry.fileName) || entry.isEncrypted())
        throw Error("文档重复或加密");
      entries.set(entry.fileName, entry);
    }
    const visited = new Set();
    const part = async (path) => {
      const entry = entries.get(path);
      if (!entry || visited.has(path))
        throw Error("Office 文档缺少有效的正文部件");
      visited.add(path);
      return parse(await collect(await zip.openReadStreamPromise(entry)));
    };
    const lines = [];
    let length = 0;
    const line = (s) => {
      length += s.length + 1;
      if (length > 1000000) throw Error("正文超过 100 万字符，请拆分文档");
      lines.push(s);
    };
    if (type === ".docx") {
      const body = child(await part("word/document.xml"), "body");
      if (!body) throw Error("文档缺少正文");
      paragraphs(body, true, line);
    } else {
      const excel = type === ".xlsx";
      const dir = excel ? "xl" : "ppt";
      const name = excel ? "workbook.xml" : "presentation.xml";
      const main = await part(dir + "/" + name);
      const rels = await part(dir + "/_rels/" + name + ".rels");
      const paths = new Map();
      for (const { attrs } of children(rels, "Relationship")) {
        if (attrs.TargetMode === "External" || !attrs.Target) continue;
        const path = posix.resolve("/", dir, attrs.Target).slice(1);
        if (
          path.startsWith(excel ? "xl/worksheets/" : "ppt/slides/") &&
          path.endsWith(".xml")
        )
          paths.set(attrs.Id, path);
      }
      const strings =
        excel && entries.has("xl/sharedStrings.xml")
          ? children(await part("xl/sharedStrings.xml"), "si").map(richText)
          : [];
      for (const { attrs } of descendants(main, excel ? "sheet" : "sldId")) {
        if (excel && (attrs.state ?? "visible") !== "visible") continue;
        const page = await part(paths.get(attrs["rel:id"]));
        if (excel) {
          let first = true;
          sheetText(page, strings, (row) => {
            if (first) line("【" + attrs.name + "】");
            first = false;
            line(row);
          });
        } else if (!off(page.attrs.show)) {
          paragraphs(page, false, line);
          line("");
        }
      }
    }
    const text = lines.join("\n").trim();
    if (!text) throw Error("未发现可读取的可见正文");
    return text;
  } finally {
    zip.close();
  }
}
