import { createHash } from "node:crypto";
import { parse } from "yaml";
import {
  constants,
  lstat,
  open,
  readFile,
  readdir,
  realpath,
} from "node:fs/promises";
import { join } from "node:path";
import { manifest, managerPath, runApproved } from "./verify.mjs";
import { samePath } from "./path.mjs";

const targets = {
  android: {
    label: "Android APK",
    args: ["build", "apk", "--release", "--no-tree-shake-icons"],
    directory: "build/app/outputs/flutter-apk",
  },
  ios: {
    label: "iOS 未签名",
    args: [
      "build",
      "ios",
      "--release",
      "--no-codesign",
      "--no-tree-shake-icons",
    ],
    directory: "build/ios/iphoneos",
  },
  macos: {
    label: "macOS 应用",
    args: ["build", "macos", "--release", "--no-tree-shake-icons"],
    directory: "build/macos/Build/Products/Release",
  },
  windows: {
    label: "Windows 应用",
    args: ["build", "windows", "--release"],
    directory: "build/windows/x64/runner/Release",
  },
  node: { label: "Node 项目", args: ["run", "build"], directory: "dist" },
};

async function regular(root, path) {
  const file = join(root, path);
  const stat = await lstat(file, { bigint: true });
  if (
    !samePath(await realpath(file), file) ||
    stat.isSymbolicLink() ||
    (stat.isFile() && stat.nlink !== 1n)
  )
    throw Error("构建目录或产物含不可用链接");
  return stat;
}

export function appleVersionArgs(raw) {
  const version = parse(raw, { maxAliasCount: 10 })?.version;
  if (version == null) return [];
  const match = /^(\d+\.\d+\.\d+)(?:-[A-Za-z0-9.-]+)?(?:\+(\d+))?$/.exec(
    String(version),
  );
  if (!match) throw Error("请核对 pubspec.yaml 中的 Apple 版本和构建号");
  return [
    "--build-name=" + match[1],
    ...(match[2] ? ["--build-number=" + match[2]] : []),
  ];
}

export async function buildChoices(root) {
  const choices = {};
  if (!root) return choices;
  for (const [key, target] of Object.entries(targets)) {
    try {
      if (key === "node") await manifest(root, "build");
      else if (
        !(await regular(root, "pubspec.yaml")).isFile() ||
        !(await regular(root, key)).isDirectory()
      )
        continue;
      choices[key] = target.label;
    } catch {}
  }
  return choices;
}

// Flutter can update Dart code without relinking the native executable.
export async function outputs(root, key) {
  const directory = targets[key].directory;
  const files = new Map();
  try {
    if (!(await regular(root, directory)).isDirectory())
      throw Error("构建输出目录无效");
  } catch (e) {
    if (e.code === "ENOENT") return files;
    throw e;
  }
  const paths = [];
  const bundles = [];
  if (key === "android") paths.push(directory + "/app-release.apk");
  else if (key === "ios") {
    const app = directory + "/Runner.app";
    bundles.push([app + "/Frameworks/App.framework/App", [app + "/Runner"]]);
  } else {
    const names = await readdir(join(root, directory), { withFileTypes: true });
    for (const entry of names) {
      if (
        key === "node" &&
        entry.isFile() &&
        /\.(html|js|mjs|cjs|css)$/.test(entry.name)
      ) {
        paths.push(directory + "/" + entry.name);
      }
      if (
        key === "macos" &&
        entry.isDirectory() &&
        entry.name.endsWith(".app")
      ) {
        const folder = directory + "/" + entry.name + "/Contents/MacOS";
        if (!(await regular(root, folder)).isDirectory()) continue;
        const binaries = await readdir(join(root, folder), {
          withFileTypes: true,
        });
        const framework =
          directory +
          "/" +
          entry.name +
          "/Contents/Frameworks/App.framework/Versions/A/App";
        bundles.push([
          framework,
          binaries
            .filter((bin) => bin.isFile())
            .map((bin) => folder + "/" + bin.name),
        ]);
      }
      if (
        key === "windows" &&
        entry.isFile() &&
        /\.(exe|dll)$/i.test(entry.name)
      )
        paths.push(directory + "/" + entry.name);
    }
  }
  for (const [framework, binaries] of bundles)
    paths.push(...binaries, framework);
  if (paths.length > 100) throw Error("构建输出过多");
  for (const path of paths) {
    try {
      const stat = await regular(root, path);
      if (stat.isFile() && stat.size > 0n) files.set(path, stamp(stat));
    } catch (e) {
      if (e.code !== "ENOENT") throw e;
    }
  }
  for (const [framework, binaries] of bundles) {
    if (!files.has(framework) || !binaries.some((path) => files.has(path))) {
      files.delete(framework);
      for (const path of binaries) files.delete(path);
    }
  }
  return files;
}
function stamp(s) {
  return [s.dev, s.ino, s.ctimeNs, s.mtimeNs, s.size].join(":");
}

async function checksum(root, path, version, signal) {
  const handle = await open(
    join(root, path),
    constants.O_RDONLY | constants.O_NOFOLLOW,
  );
  try {
    const before = await handle.stat({ bigint: true });
    if (stamp(before) !== version || before.nlink !== 1n)
      throw Error("产物已变化");
    const hash = createHash("sha256");
    for await (const chunk of handle.createReadStream({
      autoClose: false,
      signal,
    }))
      hash.update(chunk);
    if (stamp(await regular(root, path)) !== version)
      throw Error("校验期间产物已变化");
    return { path, bytes: Number(before.size), sha256: hash.digest("hex") };
  } finally {
    await handle.close();
  }
}

export async function buildProject({
  root,
  target,
  signal,
  approve,
  progress = () => {},
  timeout = 1200000,
}) {
  const options = await buildChoices(root);
  if (!Object.hasOwn(options, target)) throw Error("所选项目不支持该构建目标");
  const { directory } = targets[target];
  const config = async () => {
    if (target === "node") return manifest(root, "build");
    const stat = await regular(root, "pubspec.yaml");
    if (!stat.isFile() || stat.size > 1048576n)
      throw Error("无法读取 pubspec.yaml");
    return {
      manager: "flutter",
      raw: await readFile(join(root, "pubspec.yaml"), "utf8"),
      commands: [],
    };
  };
  const plan = await config();
  const args = [
    ...targets[target].args,
    ...(["ios", "macos"].includes(target) ? appleVersionArgs(plan.raw) : []),
  ];
  const { file, path } = await managerPath(plan.manager);
  signal.throwIfAborted();
  const details = [
    root,
    options[target],
    [file, ...args].join(" "),
    ...plan.commands,
    "校验目录 · " + directory,
  ].join("\n");
  if (!(await approve(details))) throw Error("Mac 已拒绝构建");
  signal.throwIfAborted();
  const initial = await outputs(root, target);
  if (!samePath(await realpath(root), root) || (await config()).raw !== plan.raw)
    throw Error("构建清单已变化，请重新确认");
  const env = {};
  for (const name of [
    "JAVA_HOME",
    "ANDROID_HOME",
    "ANDROID_SDK_ROOT",
    "DEVELOPER_DIR",
  ])
    if (process.env[name]) env[name] = process.env[name];
  progress("正在构建 · " + options[target]);
  const result = await runApproved({
    root,
    file,
    path,
    signal,
    timeout,
    args,
    label: "构建",
    env,
  });
  if (!result.ok) return { ...result, artifacts: [] };
  progress("正在校验产物 · SHA-256");
  const artifacts = [];
  for (const [path, version] of await outputs(root, target)) {
    if (initial.get(path) !== version)
      artifacts.push(await checksum(root, path, version, signal));
  }
  if (!artifacts.length) throw Error("未找到本次更新的非空产物 · " + directory);
  return { ...result, artifacts };
}
