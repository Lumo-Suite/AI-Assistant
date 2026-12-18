import { execFileSync } from "node:child_process";
import {
  mkdtempSync,
  mkdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as wait } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { arch } from "node:process";

const root = fileURLToPath(new URL("../", import.meta.url));
const run = (cmd, args, opts = {}) =>
  execFileSync(cmd, args, {
    cwd: root,
    encoding: "utf8",
    timeout: 240000,
    ...opts,
  })?.trim();
const sim = (...args) => run("xcrun", ["simctl", ...args]);
const helper = "com.lumosuite.qa.calendar";
const assistant = "com.lumosuite.aiAssistant";
const directory = mkdtempSync(join(tmpdir(), "calendar-test-"));
const app = join(directory, "CalendarFixture.app");
function seed(device) {
  mkdirSync(app);
  const fields = {
    CFBundleExecutable: "CalendarFixture",
    CFBundleName: "CalendarFixture",
    CFBundleIdentifier: helper,
    CFBundlePackageType: "APPL",
    CFBundleShortVersionString: "1.0",
    CFBundleVersion: "1",
    MinimumOSVersion: "17.0",
    NSCalendarsFullAccessUsageDescription:
      "Create synthetic meetings on this disposable simulator.",
  };
  const plist = join(app, "Info.plist");
  writeFileSync(plist, JSON.stringify(fields));
  run("plutil", ["-convert", "xml1", plist]);
  const sdk = run("xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"]);
  run("xcrun", [
    "--sdk",
    "iphonesimulator",
    "swiftc",
    "-parse-as-library",
    "-sdk",
    sdk,
    "-target",
    (arch === "arm64" ? "arm64" : "x86_64") + "-apple-ios17.0-simulator",
    "tests/CalendarFixture.swift",
    "-o",
    join(app, "CalendarFixture"),
  ]);
  run("codesign", ["--sign", "-", app]);
  sim("install", device, app);
  sim("privacy", device, "grant", "calendar", helper);
  sim("launch", device, helper);
  return join(
    sim("get_app_container", device, helper, "data"),
    "Documents",
    "receipt",
  );
}
async function prepare(device) {
  const receipt = seed(device);
  for (let n = 0; n < 100; n++) {
    let status;
    try {
      status = readFileSync(receipt, "utf8");
    } catch (e) {
      if (e.code !== "ENOENT") throw e;
    }
    if (status === "ready") return;
    if (status) throw Error(status);
    await wait(200);
  }
  throw Error("EventKit fixture did not finish");
}

const device = sim(
  "create",
  "Assistant Calendar Test",
  "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
);
try {
  sim("bootstatus", device, "-b");
  await prepare(device);
  const mobile = join(root, "mobile");
  const flutter = (...args) =>
    run("flutter", args, { cwd: mobile, stdio: "inherit" });
  flutter("build", "ios", "--debug", "--simulator", "--no-pub");
  sim("install", device, join(mobile, "build/ios/iphonesimulator/Runner.app"));
  for (const action of ["grant", "revoke"]) {
    sim("privacy", device, action, "calendar", assistant);
    flutter(
      "test",
      "--no-pub",
      "-d",
      device,
      "--dart-define=CALENDAR_FIXTURE=" + action,
      "integration_test/calendar_test.dart",
      "-r",
      "expanded",
    );
  }
} finally {
  try {
    sim("shutdown", device);
  } finally {
    sim("delete", device);
    rmSync(directory, { recursive: true, force: true });
  }
}
