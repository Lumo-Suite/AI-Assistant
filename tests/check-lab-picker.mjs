import { execFileSync, spawn } from "node:child_process";
import { cpSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
const dir = mkdtempSync(join(tmpdir(), "lab-picker-"));
const project = join(dir, "picker");
const run = (cmd, args, cwd = root) =>
  execFileSync(cmd, args, { cwd, encoding: "utf8", timeout: 240000 }).trim();
const sim = (...args) => run("xcrun", ["simctl", ...args]);
let device;
async function test(mode, build) {
  console.log("Testing iOS file selection", mode);
  const flutter = spawn("flutter", [
    "test", "--no-pub", "-d", device,
    "--dart-define=ISOLATED_LAB_PICKER_TEST=true",
    "--dart-define=IOS_PICKER_BACKGROUND=" + (mode === "Background"),
    "integration_test/lab_picker_test.dart", "-r", "expanded",
  ], {
    cwd: join(root, "mobile"),
    stdio: ["ignore", "pipe", "inherit"],
    timeout: 360000,
  });
  const result = new Promise((resolve, reject) => {
    flutter.once("error", reject);
    flutter.once("close", resolve);
  });
  let log = "", ui;
  flutter.stdout.setEncoding("utf8");
  flutter.stdout.on("data", (chunk) => {
    process.stdout.write(chunk);
    log += chunk;
    // Wait for installation before connecting XCTest to the Flutter process.
    if (!ui && log.includes("system document picker respects the active member")) {
      const driver = spawn("xcodebuild", [
        ...build, "-only-testing:PickerTests/PickerTests/test" + mode, "test",
      ], { cwd: project, timeout: 120000, stdio: "inherit" });
      ui = new Promise((resolve) => {
        driver.once("error", () => resolve(false));
        driver.once("close", (code) => resolve(code === 0));
      });
    }
  });
  const code = await result;
  if (!(await ui) || code !== 0 || !log.includes("+1: All tests passed!")) {
    throw Error("File picker test failed in " + mode);
  }
}

try {
  cpSync(join(root, "tests/health/picker"), project, { recursive: true });
  cpSync(join(root, "tests/health/report-qa.txt"), join(dir, "report-qa.txt"));
  run("xcodegen", ["generate"], project);
  device = sim("create", "Assistant Picker QA", "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro");
  sim("bootstatus", device, "-b");
  const build = [
    "-quiet", "-scheme", "ReportQA", "-destination", "platform=iOS Simulator,id=" + device,
    "-parallel-testing-enabled", "NO", "-derivedDataPath", "./build",
  ];
  run("xcodebuild", [...build, "build-for-testing"], project);
  sim("install", device, join(project, "build/Build/Products/Debug-iphonesimulator/LabSamples.app"));
  sim("launch", device, "com.lumosuite.qa.labsamples");
  await test("Foreground", build);
  await test("Background", build);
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
