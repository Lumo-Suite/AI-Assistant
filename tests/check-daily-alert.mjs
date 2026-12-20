import { execFileSync, spawn } from "node:child_process";
import { cpSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
const dir = mkdtempSync(join(tmpdir(), "daily-alert-"));
const project = join(dir, "driver");
const run = (cmd, args, cwd = root) =>
  execFileSync(cmd, args, { cwd, encoding: "utf8", timeout: 240000 }).trim();
const sim = (...args) => run("xcrun", ["simctl", ...args]);
let device;

try {
  // Reuse the empty simulator host without changing the picker test target.
  cpSync(join(root, "tests/health/picker"), project, { recursive: true });
  cpSync(join(root, "tests/health/report-qa.txt"), join(dir, "report-qa.txt"));
  cpSync(join(root, "tests/notifications/AlertTests.swift"), join(project, "PickerTests.swift"));
  run("xcodegen", ["generate"], project);
  device = sim("create", "Assistant Brief QA", "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro");
  sim("bootstatus", device, "-b");
  const build = [
    "-quiet", "-scheme", "ReportQA", "-destination", "platform=iOS Simulator,id=" + device,
    "-parallel-testing-enabled", "NO", "-derivedDataPath", "./build",
  ];
  run("xcodebuild", [...build, "build-for-testing"], project);
  const flutter = spawn("flutter", [
    "test", "--no-pub", "-d", device, "--dart-define=ISOLATED_IOS_ALERT_TEST=true",
    "integration_test/android_alert_test.dart", "-r", "expanded",
  ], {
    cwd: join(root, "mobile"), timeout: 360000, stdio: ["ignore", "pipe", "inherit"],
  });
  let log = "", driver;
  flutter.stdout.setEncoding("utf8");
  flutter.stdout.on("data", (chunk) => {
    process.stdout.write(chunk);
    log += chunk;
    if (driver || !log.includes("isolated device restores and delivers")) return;
    const ui = spawn("xcodebuild", [
      ...build, "-only-testing:PickerTests/AlertTests/testAllowDailyBrief", "test-without-building",
    ], { cwd: project, timeout: 120000, stdio: "inherit" });
    driver = new Promise((resolve) => {
      ui.once("error", () => resolve(false));
      ui.once("close", (code) => resolve(code === 0));
    });
  });
  const exit = await new Promise((resolve, reject) => {
    flutter.once("error", reject);
    flutter.once("close", resolve);
  });
  if (!(await driver) || exit !== 0 || !log.includes("+1: All tests passed!")) {
    throw Error("Daily notification verification failed");
  }
} finally {
  try {
    if (device) {
      try {
        sim("shutdown", device);
      } finally {
        sim("delete", device);
      }
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
