import { _electron as electron } from "playwright-core";
import executable from "electron";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";

const profile = mkdtempSync(join(tmpdir(), "assistant-windows-smoke-"));
let app;
try {
  app = await electron.launch({
    executablePath: executable,
    args: [".", "--user-data-dir=" + profile, "--use-mock-keychain"],
    timeout: 30000,
  });
  const first = await app.firstWindow();
  await first.waitForLoadState();
  const page =
    app.windows().find((window) => window.url().endsWith("#main")) || first;
  await page.waitForFunction(() => window.location.hash === "#main");
  const state = await page.evaluate(() => window.assistant.call("state", {}));
  assert.ok(state && Array.isArray(state.schedule));
  assert.ok(state && Array.isArray(state.memory));
  console.log("Windows Electron startup and IPC smoke passed");
} finally {
  await app?.close().catch(() => {});
  rmSync(profile, { recursive: true, force: true });
}
