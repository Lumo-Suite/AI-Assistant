import test from "node:test";
import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { readFileSync } from "node:fs";
import { platformName, nativeBinary } from "../desktop/platform.mjs";
import { toolCatalog } from "../desktop/tools.mjs";

test("desktop platform adapter has a safe native-helper boundary", () => {
  assert.ok(["macOS", "Windows", "Linux"].includes(platformName));
  const root = process.cwd();
  const helper = nativeBinary(root);
  if (process.platform === "darwin") {
    assert.equal(
      helper,
      existsSync(join(root, "dist", "assistant-native"))
        ? join(root, "dist", "assistant-native")
        : null,
    );
  } else {
    assert.equal(helper, null);
  }
});

test("computer tool is described as cross-platform", () => {
  assert.match(toolCatalog.mac, /desktop app/i);
  assert.match(toolCatalog.mac, /Windows/i);
});

test("Windows release and CI entry points are present", () => {
  const packageJson = JSON.parse(
    readFileSync(join(process.cwd(), "package.json"), "utf8"),
  );
  assert.match(packageJson.scripts["package:win"], /electron-builder --win nsis/);
  assert.match(packageJson.scripts["package:win:portable"], /portable/);
  assert.equal(packageJson.build.win.target[0].target, "nsis");
  assert.match(
    readFileSync(join(process.cwd(), ".github/workflows/windows.yml"), "utf8"),
    /flutter build windows --release/,
  );
});
