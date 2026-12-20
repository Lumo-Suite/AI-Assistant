import { execFileSync, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { mkdtempSync, rmSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

// Use only a newly created AVD. Never accept an existing device as a target.
const sdk =
  process.env.ANDROID_HOME ||
  process.env.ANDROID_SDK_ROOT ||
  join(homedir(), "Library/Android/sdk");
const mobile = new URL("../mobile/", import.meta.url);
const token = randomBytes(12).toString("hex");
const avd = "AssistantPower" + token;
const avdHome = mkdtempSync(join(tmpdir(), "assistant-power-"));
const env = { ...process.env, ANDROID_AVD_HOME: avdHome };
const serial = "emulator-5574";
const app = "com.lumosuite.ai_assistant";
const adb = join(sdk, "platform-tools/adb");
const run = (binary, args, options = {}) =>
  execFileSync(binary, args, {
    cwd: mobile,
    env,
    timeout: 30000,
    encoding: "utf8",
    stdio: "pipe",
    ...options,
  })?.trim();
const device = (...args) => run(adb, ["-s", serial, ...args]);
const build = (...args) =>
  run("flutter", ["build", "apk", "--debug", "--no-pub", ...args], {
    stdio: "inherit",
    timeout: 300000,
  });
let emulator;
let bootId;

async function powerOff() {
  if (!emulator || emulator.exitCode !== null || emulator.signalCode) return;
  const stopped = once(emulator, "exit");
  emulator.kill("SIGKILL");
  const [, signal] = await stopped;
  if (signal !== "SIGKILL") throw Error("Unexpected emulator shutdown");
}

async function boot() {
  if (
    run(adb, ["devices"])
      .split("\n")
      .some((line) => line.startsWith(serial + "\t"))
  ) {
    throw Error("Test port is in use");
  }
  emulator = spawn(
    join(sdk, "emulator/emulator"),
    [
      "-avd",
      avd,
      "-port",
      serial.split("-")[1],
      "-no-window",
      "-no-audio",
      "-no-boot-anim",
      "-no-snapshot",
      "-gpu",
      "swiftshader_indirect",
    ],
    { env, stdio: ["ignore", "ignore", "inherit"] },
  );
  await once(emulator, "spawn");
  for (let i = 0; i < 150; i++) {
    await delay(1000);
    if (emulator.exitCode !== null || emulator.signalCode) {
      throw Error("Emulator exited before boot");
    }
    if (!run(adb, ["devices"]).includes(serial + "\tdevice")) continue;
    if (device("emu", "avd", "name").split(/\r?\n/)[0] !== avd) {
      throw Error("Unexpected emulator identity");
    }
    if (device("shell", "getprop", "sys.boot_completed") !== "1") continue;
    const id = device("shell", "cat", "/proc/sys/kernel/random/boot_id");
    if (!/^[0-9a-f-]{36}$/.test(id) || id === bootId)
      throw Error("Expected cold boot");
    bootId = id;
    console.log("Booted", id);
    return;
  }
  throw Error("Timed out waiting for boot");
}

async function reach(expected) {
  device("shell", "am", "start", "-n", app + "/.MainActivity");
  let status = "";
  for (let i = 0; i < 120; i++) {
    await delay(400);
    try {
      status = device(
        "shell",
        "run-as",
        app,
        "cat",
        "code_cache/test.crash." + token,
      );
    } catch (error) {
      if (!String(error.stderr).includes("No such file")) throw error;
      continue;
    }
    if (status.startsWith("error")) throw Error(status);
    if (status === expected) return;
  }
  throw Error("Expected " + expected + ", last marker " + status);
}

try {
  run(
    join(sdk, "cmdline-tools/latest/bin/avdmanager"),
    [
      "create",
      "avd",
      "--name",
      avd,
      "--device",
      "pixel_6",
      "--package",
      "system-images;android-35;google_apis;" +
        (process.arch === "arm64" ? "arm64-v8a" : "x86_64"),
    ],
    { stdio: "inherit" },
  );
  try {
    build(
      "--target=tool/storage_crash.dart",
      "--dart-define=STORAGE_FIXTURE=" + token,
    );
    await boot();
    device("install", "-t", "build/app/outputs/flutter-apk/app-debug.apk");
    // Let Flutter finish extracting the debug kernel before any test transactions.
    await reach("installed");
    device("shell", "am", "force-stop", app);
    device("shell", "sync");
    for (const step of [
      "writing",
      "rotating",
      "retiring",
      "removed",
      "restoring",
      "committed",
      "verified",
    ]) {
      if (step !== "writing") await boot();
      await reach(step);
      if (step === "verified") break;
      await powerOff();
      console.log("Stopped Android VM at", step);
      await delay(2000);
    }
    console.log(
      "Verified integrity, versions, retirement, restored ledger and audit",
    );
  } finally {
    await powerOff();
    build("--target=lib/main.dart");
  }
} finally {
  rmSync(avdHome, { recursive: true, force: true });
}
