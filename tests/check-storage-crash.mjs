import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { readFileSync, unlinkSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as delay } from "node:timers/promises";

const simulator = process.argv[2];
if (!/^[a-f0-9-]{36}$/i.test(simulator))
  throw Error("Specify a booted iOS test simulator UUID");
const token = randomBytes(12).toString("hex");
const app = "com.lumosuite.aiAssistant";
const cwd = fileURLToPath(new URL("../mobile/", import.meta.url));
const run = (...args) =>
  execFileSync("xcrun", ["simctl", args[0], simulator, ...args.slice(1)], {
    cwd,
    encoding: "utf8",
  }).trim();
const runner = "build/ios/iphonesimulator/Runner.app";
execFileSync(
  "flutter",
  [
    "build",
    "ios",
    "--simulator",
    "--no-pub",
    "--target=tool/storage_crash.dart",
    "--dart-define=STORAGE_FIXTURE=" + token,
  ],
  { cwd, stdio: "inherit" },
);
async function stage(marker, expected) {
  run("launch", app);
  try {
    for (let i = 0; i < 180; i++) {
      await delay(250);
      try {
        const status = readFileSync(marker, "utf8");
        if (status.startsWith("error")) throw Error(status);
        if (status === expected) return;
      } catch (e) {
        if (e.code !== "ENOENT") throw e;
      }
    }
    throw Error("Timed out waiting for " + expected);
  } finally {
    run("terminate", app);
  }
}
try {
  run("install", runner);
  const marker = join(
    run("get_app_container", app, "data"),
    "tmp",
    "test.crash." + token,
  );
  await stage(marker, "writing");
  console.log("Stopped simulator fixture before SQLite commit");
  await stage(marker, "rotating");
  console.log("Verified write rollback and stopped during key rotation");
  await stage(marker, "retiring");
  console.log("Verified rotation rollback and stopped before old key removal");
  await stage(marker, "removed");
  console.log("Verified committed rotation and stopped after old key removal");
  await stage(marker, "restoring");
  console.log("Verified cleanup retry and stopped before restore commit");
  await stage(marker, "verified");
  unlinkSync(marker);
  console.log(
    "Verified integrity, version count, encrypted ledger, restore retry and audit after relaunch",
  );
} finally {
  execFileSync(
    "flutter",
    ["build", "ios", "--simulator", "--no-pub", "--target=lib/main.dart"],
    { cwd, stdio: "inherit" },
  );
  run("install", runner);
  run("launch", app);
  console.log("Reinstalled and launched the regular application");
}
