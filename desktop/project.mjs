import {
  realpath,
  open,
  readdir,
  lstat,
  rename,
  unlink,
  mkdir,
  rmdir,
  constants,
} from "node:fs/promises";
import { join, dirname, basename, extname } from "node:path";
import { randomUUID } from "node:crypto";
import { createPatch } from "diff";
import { runTurn } from "./harness.mjs";
import { samePath } from "./path.mjs";

const excluded = new Set([
  "node_modules",
  "vendor",
  "dist",
  "target",
  "build",
  "out",
  "coverage",
  "release",
]);
const valid = (name) =>
  name &&
  !name.startsWith(".") &&
  !excluded.has(name) &&
  !/[\\:\x00-\x1f]/.test(name) &&
  !/(secret|credential|private[-_]?key|password)/i.test(name);
const extensions = new Set(
  "js mjs cjs jsx ts mts cts tsx json css html md txt py swift rs go java kt vue svelte rb c cpp h cs php yaml yml toml sql xml scss sh dart".split(
    " ",
  ),
);
const maxBytes = 1024 * 1024;

// Match the OneRivo workspace boundary and text-file limit. All paths are project relative.
async function target(root, path, allowMissing = false) {
  if (!path || path === ".") return root;
  const names = path.split("/");
  if (!names.every(valid)) throw Error("请选择项目内的普通路径");
  let current = root;
  for (const [index, name] of names.entries()) {
    current = join(current, name);
    try {
      const info = await lstat(current);
      if (
        info.isSymbolicLink() ||
        (info.isFile() && info.nlink > 1) ||
        !samePath(await realpath(current), current)
      )
        throw Error("项目链接不可用");
    } catch (error) {
      if (
        !allowMissing ||
        error.code !== "ENOENT" ||
        index !== names.length - 1
      )
        throw error;
    }
  }
  return current;
}
async function readCode(file, table = false) {
  if (!table && !extensions.has(extname(file).slice(1).toLowerCase()))
    throw Error("请选择源码或文本文档");
  const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const stat = await handle.stat();
    if (!stat.isFile() || stat.size > maxBytes || stat.nlink !== 1)
      throw Error("仅支持 1 MB 以内的普通文件");
    const data = await handle.readFile();
    if (data.length > maxBytes || data.includes(0)) throw Error("文件不可编辑");
    return {
      text: new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(
        data,
      ),
      mode: stat.mode & 0o777,
    };
  } finally {
    await handle.close();
  }
}
export async function projectAction(
  { root, signal, review, record, createTable = false },
  { op, path = ".", text, offset = 0 },
) {
  signal.throwIfAborted();
  if (
    createTable &&
    (op !== "write" || !/^table-[a-f0-9-]{36}\.csv$/i.test(path))
  )
    throw Error("表格路径无效");
  if (!samePath(await realpath(root), root)) throw Error("项目目录已变化");
  const file = await target(root, path, op === "write" || op === "mkdir");
  if (op === "list")
    return (await readdir(file, { withFileTypes: true }))
      .filter((f) => valid(f.name) && !f.isSymbolicLink())
      .map((f) => f.name + (f.isDirectory() ? "/" : ""))
      .slice(0, 300);
  if (file === root) throw Error("请选择文件");
  if (op === "mkdir") {
    if (!(await review(path, "新建目录 " + path))) throw Error("已拒绝");
    await target(root, path, true);
    signal.throwIfAborted();
    await mkdir(file);
    record?.({ path, kind: "directory", identity: await lstat(file) });
    return "已创建目录 " + path;
  }
  let before;
  try {
    before = await readCode(file, createTable);
    if (createTable) throw Error("导出文件已存在，请核对历史任务");
  } catch (error) {
    if (op !== "write" || error.code !== "ENOENT") throw error;
  }
  if (op === "read")
    return {
      text: before.text.slice(offset, offset + 24000),
      length: before.text.length,
    };
  if (
    op !== "write" ||
    typeof text !== "string" ||
    text.includes("\0") ||
    Buffer.byteLength(text) > maxBytes
  )
    throw Error("写入内容无效");
  if (before?.text === text) return "无改动";
  const diff = createPatch(path, before?.text || "", text);
  if (!(await review(path, diff))) throw Error("改动已拒绝");
  signal.throwIfAborted();
  const temporary = join(dirname(file), ".assistant-" + randomUUID());
  const handle = await open(
    temporary,
    "wx",
    before?.mode ?? (createTable ? 0o600 : 0o644),
  );
  try {
    try {
      await handle.writeFile(text);
    } finally {
      await handle.close();
    }
    await target(root, path, true);
    if (before) {
      const current = await readCode(file);
      if (current.text !== before.text || current.mode !== before.mode)
        throw Error("原文件已变化，请重新读取");
      signal.throwIfAborted();
      await rename(temporary, file);
    } else {
      const { link } = await import("node:fs/promises");
      signal.throwIfAborted();
      await link(temporary, file);
    }
  } finally {
    await unlink(temporary).catch(() => {});
  }
  record?.({
    path,
    kind: createTable ? "table" : "file",
    before,
    after: { text, mode: (await lstat(file)).mode & 0o777 },
  });
  return "已保存 " + path;
}

export async function verifyTable(root, path, text) {
  if (
    !/^table-[a-f0-9-]{36}\.csv$/i.test(path) ||
    !samePath(await realpath(root), root)
  )
    throw Error("项目目录或路径已变化");
  const actual = await readCode(await target(root, path), true);
  if (actual.text !== text) throw Error("导出后文件已变化，请核对");
  return Buffer.from(actual.text);
}

export async function revertEdit({ root, signal, approve }, edit) {
  const { path, kind, before, after } = edit;
  const check = async () => {
    signal.throwIfAborted();
    if (!samePath(await realpath(root), root)) throw Error("项目目录已变化");
    const file = await target(root, path);
    if (kind === "directory") {
      const current = await lstat(file);
      if (
        !current.isDirectory() ||
        current.ino !== edit.identity.ino ||
        current.dev !== edit.identity.dev ||
        (await readdir(file)).length
      )
        throw Error("目录已变化或非空");
    } else {
      const current = await readCode(file, kind === "table");
      if (current.text !== after.text || current.mode !== after.mode)
        throw Error("文件已变化，不能撤销");
    }
    return file;
  };
  await check();
  const diff =
    kind === "directory"
      ? "删除空目录 " + path
      : createPatch(path, after.text, before?.text ?? "");
  if (!(await approve({ path, diff, remove: !before })))
    throw Error("已取消撤销");
  const file = await check();
  signal.throwIfAborted();
  if (kind === "directory") return rmdir(file);
  if (!before) return unlink(file);
  const temporary = join(dirname(file), ".assistant-" + randomUUID());
  const handle = await open(temporary, "wx", 0o600);
  try {
    try {
      await handle.writeFile(before.text);
      await handle.chmod(before.mode);
    } finally {
      await handle.close();
    }
    await check();
    signal.throwIfAborted();
    await rename(temporary, file);
  } finally {
    await unlink(temporary).catch(() => {});
  }
}

export async function projectTurn({
  root,
  home,
  profile,
  text,
  signal,
  review,
  progress,
  saved,
  record,
}) {
  const workspace = join(home, "projects", randomUUID());
  return runTurn({
    home: workspace,
    id: randomUUID(),
    signal,
    input: text,
    config: {
      ...profile,
      prompt:
        "你是项目开发助理。仅操作选定项目 " +
        basename(root) +
        "，先查看文件，按要求提出小范围修改。每次写入均需用户审阅。严格依据实际工具结果汇报，不得声称已运行测试或命令。",
    },
    tools: {
      project:
        'Project files. Use {op:"list"|"mkdir"|"read"|"write",path:"relative path",offset?:number,text?:string}. Read returns up to 24000 characters. Write complete UTF-8 content, always requires interactive approval.',
    },
    invoke: async (action, data) => {
      if (action === "delta") return "";
      if (action !== "project") throw Error("工具不可用");
      progress(data.op + " · " + String(data.path || ".").slice(0, 120));
      try {
        const result = await projectAction(
          { root, signal, review, record },
          data,
        );
        if (["write", "mkdir"].includes(data.op) && result !== "无改动")
          saved?.(data.path);
        return result;
      } catch (error) {
        signal.throwIfAborted();
        return "未执行 " + (error.code || error.message);
      }
    },
  });
}
