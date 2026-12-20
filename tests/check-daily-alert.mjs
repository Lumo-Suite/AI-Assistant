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
  if (process.argv.includes("--reboot")) {
    const mobile = join(root, "mobile");
    const bundle = "com.lumosuite.aiAssistant";
    const test = (name) => {
      const log = execFileSync("xcodebuild", [
        ...build.slice(1), "-only-testing:PickerTests/AlertTests/" + name, "test-without-building",
      ], { cwd: project, timeout: 230000, encoding: "utf8" });
      if (!log.includes(name + "]' passed")) throw Error("Missing test result for " + name);
      console.log(name, "passed");
    };
    const ios = ["build", "ios", "--simulator", "--debug", "--no-pub"];
    try {
      run("flutter", [...ios, "--target=tool/daily_alert_boot.dart",
        "--dart-define=ISOLATED_IOS_ALERT_TEST=true"], mobile);
      sim("install", device, join(mobile, "build/ios/iphonesimulator/Runner.app"));
    } finally {
      run("flutter", [...ios, "--target=lib/main.dart"], mobile);
    }
    sim("launch", device, bundle);
    test("testScheduleBeforeReboot");
    sim("shutdown", device);
    sim("bootstatus", device, "-b");
    console.log("Restarted simulator, awaiting daily brief");
    test("testTapAfterReboot");
  } else {
    await verifyDelivery(build);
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

async function verifyDelivery(build) {
  const returnDenied = process.argv.includes("--deny-return");
  const deny = returnDenied || process.argv.includes("--deny");
  const fixture = deny ? "notification_settings" : "android_alert";
  const uiTest = returnDenied ? "testDenyThenReturn" :
    deny ? "testDenyThenGrantInSettings" : "testAllowDailyBrief";
  const flutter = spawn("flutter", [
    "test", "--no-pub", "-d", device, "--dart-define=ISOLATED_IOS_ALERT_TEST=true",
    ...(returnDenied ? ["--dart-define=RETURN_WITHOUT_GRANT=true"] : []),
    "integration_test/" + fixture + "_test.dart", "-r", "expanded",
  ], {
    cwd: join(root, "mobile"), timeout: 360000, stdio: ["ignore", "pipe", "inherit"],
  });
  let log = "", driver;
  flutter.stdout.setEncoding("utf8");
  flutter.stdout.on("data", (chunk) => {
    process.stdout.write(chunk);
    log += chunk;
    if (driver || !log.includes(deny ? "isolated denial" : "isolated device restores and delivers")) return;
    const ui = spawn("xcodebuild", [
      ...build.slice(1), "-only-testing:PickerTests/AlertTests/" + uiTest, "test-without-building",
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
}
